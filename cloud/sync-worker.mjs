const token = /^[A-Za-z0-9+/]{43}=$/;
const idPattern = /^[a-f0-9]{32}$/;
const resources = new Set(["schedule", "tasks", "exams", "preferences"]);
async function ownerId(auth) {
  const bytes = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(auth),
  );
  return Array.from(new Uint8Array(bytes), (b) =>
    b.toString(16).padStart(2, "0"),
  ).join("");
}
export async function syncRequest(req, env) {
  const request = crypto.randomUUID(),
    origin = req.headers.get("origin");
  const headers = {
    "Content-Type": "application/json",
    "Cache-Control": "no-store",
    "X-Request-Id": request,
    "Access-Control-Allow-Origin": origin || env.ORIGIN,
    "Access-Control-Allow-Headers": "authorization,content-type,x-device",
    "Access-Control-Allow-Methods": "GET,POST,OPTIONS",
    "Access-Control-Expose-Headers": "X-Request-Id",
    Vary: "Origin",
  };
  const send = (status, data = {}) =>
    new Response(status === 204 ? null : JSON.stringify(data), {
      status,
      headers,
    });
  if (
    origin &&
    origin !== env.ORIGIN &&
    !/^http:\/\/(127\.0\.0\.1|localhost):\d+$/.test(origin)
  )
    return new Response(null, { status: 403 });
  if (req.method === "OPTIONS") return send(204);
  const url = new URL(req.url),
    path = url.pathname.split("/");
  if (path[1] !== "v2" || !path[2] || path.length > 4 || url.search)
    return send(404);
  const [, , scope, action] = path,
    device = req.headers.get("x-device") || "";
  const auth = req.headers.get("authorization")?.match(/^Bearer (.+)$/)?.[1];
  if (!auth || !token.test(auth) || !idPattern.test(device)) return send(401);
  const owner = await ownerId(auth),
    stamp = Date.now(),
    post = req.method === "POST";
  // The QA deployment accepts only pre-authorized synthetic namespaces.
  if (
    env.SYNC_MODE !== "accounts" &&
    !env.SYNC_OWNERS?.split(",").includes(owner)
  )
    return send(403);
  const q = (sql, ...args) => env.DB.prepare(sql).bind(...args);
  try {
    if (!post && req.method !== "GET") return send(405);
    let data;
    if (post) {
      if (!req.headers.get("content-type")?.startsWith("application/json"))
        return send(415);
      const max = scope === "devices" ? 1024 : 512000;
      if (Number(req.headers.get("content-length")) > max) return send(413);
      const text = await req.text();
      if (text.length > max) return send(413);
      try {
        data = JSON.parse(text);
      } catch {
        return send(400);
      }
      if (!data || typeof data !== "object") return send(400);
    }
    if (scope === "devices" && post && !action) {
      if (!["android", "ios", "windows", "web"].includes(data.platform))
        return send(400);
      await q(
        "INSERT INTO sync_devices(owner,device,platform,seen) VALUES(?,?,?,?) ON CONFLICT(owner,device) DO NOTHING",
        owner,
        device,
        data.platform,
        stamp,
      ).run();
    }
    const active = await q(
      "SELECT seen FROM sync_devices WHERE owner=? AND device=? AND revoked=0",
      owner,
      device,
    ).first();
    if (!active) return send(403);
    if (stamp - active.seen > 300000)
      await q(
        "UPDATE sync_devices SET seen=? WHERE owner=? AND device=? AND revoked=0",
        stamp,
        owner,
        device,
      ).run();
    if (scope === "devices") {
      if (action === "revoke" && post) {
        if (!idPattern.test(data.device) || data.device === device)
          return send(400);
        await q(
          "UPDATE sync_devices SET revoked=1 WHERE owner=? AND device=?",
          owner,
          data.device,
        ).run();
      } else if (action) return send(404);
      const list = await q(
        "SELECT device,platform,seen FROM sync_devices WHERE owner=? AND revoked=0 ORDER BY seen DESC",
        owner,
      ).all();
      return send(200, { devices: list.results });
    }
    const term=/^schedule-(\d{4})-(\d{4})-[12]$/.exec(scope);
    if (!resources.has(scope) && !(term && Number(term[2])===Number(term[1])+1)) return send(404);
    if (!post) {
      if (action === "history") {
        const list = await q(
          "SELECT version,stamp,device FROM sync_history WHERE owner=? AND scope=? ORDER BY version DESC LIMIT 30",
          owner,
          scope,
        ).all();
        return send(200, { history: list.results });
      }
      if (action && !/^[1-9]\d{0,9}$/.test(action)) return send(400);
      const row = action
        ? await q(
            "SELECT version,stamp,box FROM sync_history WHERE owner=? AND scope=? AND version=?",
            owner,
            scope,
            +action,
          ).first()
        : await q(
            "SELECT version,stamp,box FROM sync_history WHERE owner=? AND scope=? ORDER BY version DESC LIMIT 1",
            owner,
            scope,
          ).first();
      return row
        ? send(200, row)
        : action
          ? send(404)
          : send(200, { version: 0 });
    }
    if (
      action ||
      !Number.isSafeInteger(data.base) ||
      data.base < 0 ||
      typeof data.box !== "string" ||
      !/^[A-Za-z0-9+/]{16}\.[A-Za-z0-9+/]{22,}={0,2}$/.test(data.box)
    )
      return send(400);
    // Compare and append in one SQLite statement. A failed comparison never changes history.
    const row = await q(
      `INSERT INTO sync_history(owner,scope,version,stamp,device,box)
      SELECT ?,?,?,?,?,? WHERE ?=COALESCE((SELECT MAX(version) FROM sync_history WHERE owner=? AND scope=?),0)
      AND EXISTS(SELECT 1 FROM sync_devices WHERE owner=? AND device=? AND revoked=0)
      ON CONFLICT(owner,scope,version) DO NOTHING RETURNING version`,
      owner,
      scope,
      data.base + 1,
      stamp,
      device,
      data.box,
      data.base,
      owner,
      scope,
      owner,
      device,
    ).first();
    return row ? send(201, row) : send(409);
  } catch (e) {
    console.error("sync", request, e.name);
    return send(503);
  }
}
export default { fetch: syncRequest };
