import { AwsClient } from "aws4fetch";
const valid = (s) => typeof s === "string" && /^[A-Za-z0-9+/]{43}=$/.test(s);
const token = () =>
  btoa(String.fromCharCode(...crypto.getRandomValues(new Uint8Array(32))));
const digest = async (s) =>
  btoa(
    String.fromCharCode(
      ...new Uint8Array(
        await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s)),
      ),
    ),
  );
async function remote(url, init, id) {
  const r = await fetch(url, {
    ...init,
    // Workers supports manual redirects. Reject all 3xx in the !ok branch.
    redirect: "manual",
    signal: AbortSignal.timeout(8000),
  });
  if (!r.ok) {
    console.error(
      id,
      r.headers.get("x-reqid") || r.headers.get("x-request-id"),
      r.status,
      r.status === 429 || r.status >= 500 ? "transient" : "rejected",
    );
    throw Error("upstream " + r.status);
  }
  return r;
}
function backupPath(folder, account, seconds) {
  const stamp = new Date((seconds + 8 * 3600) * 1000)
    .toISOString().slice(0, 19).replace("T", "_").replaceAll(":", "-");
  return `backups/${folder}/${stamp}_课表_${account}.bin`;
}

async function object(env, key, id, body) {
  const region = env.REGION;
  if (
    !/^[a-z]+-[a-z]+-\d+$/.test(region) ||
    !/^[a-z0-9-]{3,100}$/.test(env.BUCKET || "") ||
    !env.ACCESS_KEY ||
    !env.SECRET_KEY
  )
    throw Error("storage config");
  const client = new AwsClient({
    accessKeyId: env.ACCESS_KEY,
    secretAccessKey: env.SECRET_KEY,
    service: "s3",
    region,
    retries: 0,
  });
  const req = await client.sign(
    "https://s3." + region + ".qiniucs.com/" + env.BUCKET + "/" + key.split("/").map(encodeURIComponent).join("/"),
    { method: body ? "PUT" : "GET", body },
  );
  return remote(req, {}, id);
}
async function alert(env, email, id) {
  if (!email || !env.BREVO_KEY || !env.SENDER) return;
  await remote(
    "https://api.brevo.com/v3/smtp/email",
    {
      method: "POST",
      headers: { "api-key": env.BREVO_KEY, "Content-Type": "application/json" },
      body: JSON.stringify({
        sender: { email: env.SENDER },
        to: [{ email }],
        subject: "协和课表恢复提醒",
        textContent:
          "15 分钟内恢复验证连续失败 5 次，已暂停验证。若非本人操作，请联系管理员。",
      }),
    },
    id,
  );
}
export default {
  async scheduled(event, env) {
    const now = Math.floor(Date.now() / 1000);
    for (const sql of [
      "DELETE FROM grants WHERE expires<=?",
      "DELETE FROM links WHERE expires<=?",
      "DELETE FROM audit WHERE at<=?-2592000",
    ])
      await env.DB.prepare(sql).bind(now).run();
  },
  async fetch(req, env, ctx) {
    const id = crypto.randomUUID(),
      now = Math.floor(Date.now() / 1000);
    const headers = {
      "Cache-Control": "no-store",
      "X-Request-Id": id,
      "Access-Control-Allow-Origin": env.ORIGIN,
      "Access-Control-Allow-Headers":
        "authorization,if-none-match,x-request-id,content-type",
      "Access-Control-Allow-Methods": "GET,POST,OPTIONS",
      "Access-Control-Expose-Headers": "ETag,X-Request-Id",
    };
    const send = (status, data = null, etag) =>
      new Response(data, {
        status,
        headers: { ...headers, ...(etag ? { ETag: etag } : {}) },
      });
    const q = (sql, ...args) => env.DB.prepare(sql).bind(...args);
    const audit = (owner, event) =>
      q("INSERT INTO audit VALUES(?,?,?,?)", now, owner, event, id).run();
    try {
      if (req.headers.has("Origin") && req.headers.get("Origin") !== env.ORIGIN)
        return send(403);
      if (req.method === "OPTIONS") return send(204);
      const auth = req.headers
        .get("Authorization")
        ?.match(/^Bearer (.+)$/)?.[1];
      if (!valid(auth)) return send(401);
      const hash = await digest(auth),
        route = req.method + " " + new URL(req.url).pathname;
      let snapshot;
      if (route === "GET /pair") {
        const item = await q(
          "DELETE FROM links WHERE token=? AND expires>? RETURNING payload",
          hash,
          now,
        ).first();
        return item ? send(200, item.payload) : send(204);
      }
      if (route === "GET /latest") {
        snapshot = await q(
          "SELECT s.* FROM accounts a JOIN snapshots s ON a.id=s.owner WHERE a.reader=? ORDER BY version DESC LIMIT 1",
          hash,
        ).first();
      } else if (route === "GET /restore") {
        const grant = await q(
          "DELETE FROM grants WHERE token=? AND expires>? RETURNING version",
          hash,
          now,
        ).first();
        if (!grant) return send(403);
        snapshot = await q(
          "SELECT * FROM snapshots WHERE version=?",
          grant.version,
        ).first();
        if (snapshot) await audit(snapshot.owner, "restore");
      } else if (req.method === "POST") {
        const length = Number(req.headers.get("content-length"));
        if (!length || length > 512000) return send(413);
        const admin = route.startsWith("POST /admin/");
        if (admin && (!env.ADMIN_HASH || hash !== env.ADMIN_HASH))
          return send(403);
        let data;
        try {
          data = await req.json();
          if (!data || typeof data !== "object") return send(400);
        } catch {
          return send(400);
        }
        if (route === "POST /admin/archive") {
          const { owner, folder, version } = data;
          if (typeof owner !== "string" || typeof folder !== "string" ||
              !/^(?:[0-9]{5,20}|测试-网页|测试-接口|测试-桌面|个人-待补学号)$/.test(folder))
            return send(400);
          // One historical version per call. Never delete the source or change the reader.
          const row = await q(
            "SELECT s.*, a.rowid AS number FROM snapshots s JOIN accounts a ON s.owner=a.id WHERE s.owner=? AND s.payload LIKE ? ORDER BY version LIMIT 1",
            owner, "backups/" + owner + "/%",
          ).first();
          if (!row) return send(204);
          const target = backupPath(folder, row.number, row.created);
          if (version === undefined)
            return send(200, JSON.stringify({ version: row.version, target }));
          if (version !== row.version) return send(409);
          const original = await (await object(env, row.payload, id)).text();
          if (!original) return send(502);
          await object(env, target, id, original);
          const copy = await (await object(env, target, id)).text();
          if (original !== copy) return send(502);
          const moved = await q(
            "UPDATE snapshots SET payload=? WHERE version=? AND owner=? AND payload=? RETURNING version",
            target, row.version, owner, row.payload,
          ).first();
          if (!moved) return send(409);
          await audit(owner, "archive");
          return send(200, JSON.stringify({ version, target }));
        }
        if (route === "POST /admin/enroll") {
          if (data.email && !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(data.email))
            return send(400);
          const owner = crypto.randomUUID(),
            writer = token(),
            proof = token();
          await q(
            "INSERT INTO accounts(id,writer,proof,email) VALUES(?,?,?,?)",
            owner,
            await digest(writer),
            await digest(proof),
            data.email || null,
          ).run();
          await audit(owner, "enroll");
          return send(201, JSON.stringify({ owner, writer, proof }));
        }
        if (route === "POST /admin/grant") {
          const account = await q(
            "SELECT * FROM accounts WHERE id=?",
            data.owner || "",
          ).first();
          if (!account) return send(403);
          if (account.window > now - 900 && account.fails >= 5)
            return send(429);
          if (
            !valid(data.proof) ||
            (await digest(data.proof)) !== account.proof
          ) {
            const row = await q(
              "UPDATE accounts SET fails=CASE WHEN window<=? THEN 1 ELSE fails+1 END,window=CASE WHEN window<=? THEN ? ELSE window END WHERE id=? RETURNING fails",
              now - 900,
              now - 900,
              now,
              account.id,
            ).first();
            await audit(account.id, "denied");
            if (row.fails === 5)
              ctx.waitUntil(
                alert(env, account.email, id).catch((e) =>
                  console.error(id, e.name),
                ),
              );
            return send(403);
          }
          const snap = await q(
            "SELECT version FROM snapshots WHERE owner=? AND (? IS NULL OR version=?) ORDER BY version DESC LIMIT 1",
            account.id,
            data.version ?? null,
            data.version ?? null,
          ).first();
          if (!snap) return send(404);
          const grant = token();
          await q(
            "INSERT INTO grants VALUES(?,?,?)",
            await digest(grant),
            snap.version,
            now + 300,
          ).run();
          await q("UPDATE accounts SET fails=0 WHERE id=?", account.id).run();
          await audit(account.id, "grant");
          return send(201, grant);
        }
        if (route === "POST /pair") {
          const { read, token, box, expires } = data;
          if (
            !valid(read) ||
            !valid(token) ||
            !Number.isInteger(expires) ||
            expires <= now ||
            expires > now + 150 ||
            typeof box !== "string" ||
            !/^[A-Za-z0-9+/]{16}\.[A-Za-z0-9+/]{143}=$/.test(box)
          )
            return send(400);
          const owner = await q(
            "SELECT id FROM accounts WHERE writer=? AND reader=? AND EXISTS (SELECT 1 FROM snapshots WHERE owner=accounts.id)",
            hash,
            await digest(read),
          ).first();
          if (!owner) return send(403);
          const link = await q(
            "INSERT OR IGNORE INTO links(token,payload,expires) VALUES(?,?,?) RETURNING expires",
            await digest(token),
            box,
            expires,
          ).first();
          if (!link) return send(409);
          await audit(owner.id, "pair");
          return send(201);
        }
        if (route !== "POST /publish") return send(404);
        const { read, box, studentId } = data;
        if (studentId !== undefined &&
            (typeof studentId !== "string" || !/^[0-9]{5,20}$/.test(studentId)))
          return send(400);
        if (
          !valid(read) ||
          typeof box !== "string" ||
          !/^[A-Za-z0-9+/]{16}\.[A-Za-z0-9+/]{24,}={0,2}$/.test(box)
        )
          return send(400);
        const reader = await digest(read);
        const owner = await q(
          "SELECT id, rowid AS number FROM accounts WHERE writer=? AND (reader IS NULL OR reader=?)",
          hash,
          reader,
        ).first();
        if (!owner) return send(403);
        // Old clients omit the label. Keep using the last known folder for this writer.
        const prior = await q(
          "SELECT payload FROM snapshots WHERE owner=? ORDER BY version DESC LIMIT 1",
          owner.id,
        ).first();
        const previous = prior?.payload.match(/^backups\/([0-9]{5,20}|测试-网页|测试-接口|测试-桌面|个人-待补学号)\//)?.[1];
        const folder = studentId || previous || "待补学号-" + owner.number;
        const key = backupPath(folder, owner.number, now);
        const lock = await q(
          "UPDATE accounts SET reader=?, last_upload=? WHERE id=? AND (reader IS NULL OR reader=?) AND last_upload<=? RETURNING id",
          reader,
          now,
          owner.id,
          reader,
          now - 60,
        ).first();
        if (!lock) return send(429);
        await object(env, key, id, box);
        const row = await q(
          "INSERT INTO snapshots(owner,created,payload) VALUES(?,?,?) RETURNING version",
          owner.id,
          now,
          key,
        ).first();
        return send(201, null, '"' + row.version + '"');
      } else return send(405);
      if (!snapshot) return send(404);
      const etag = '"' + snapshot.version + '"';
      if (route === "GET /latest" && req.headers.get("if-none-match") === etag)
        return send(304, null, etag);
      const r = await object(env, snapshot.payload, id);
      return send(200, r.body, etag);
    } catch (e) {
      console.error(id, e.name);
      return send(502);
    }
  },
};
