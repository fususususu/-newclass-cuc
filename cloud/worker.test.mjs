import { test } from "node:test";
import assert from "node:assert/strict";
import { DatabaseSync } from "node:sqlite";
import { readFileSync } from "node:fs";
import { createHash } from "node:crypto";
import worker from "./worker.mjs";
import { open, secret, seal } from "../pwa/vault.mjs";
test("encrypted upload, role separation, replay, expiration and lockout", async (t) => {
  const db = new DatabaseSync(":memory:");
  db.exec(readFileSync(new URL("./schema.sql", import.meta.url), "utf8"));
  const DB = {
    prepare: (sql) => ({
      bind: (...args) => ({
        first: () => db.prepare(sql).get(...args),
        run: () => db.prepare(sql).run(...args),
      }),
    }),
  };
  const admin = secret(),
    env = {
      DB,
      ADMIN_HASH: createHash("sha256").update(admin).digest("base64"),
      ORIGIN: "https://example.org",
      REGION: "cn-east-1",
      BUCKET: "test-bucket",
      ACCESS_KEY: "fixture",
      SECRET_KEY: "fixture",
      SENDER: "test@example.org",
      BREVO_KEY: "dummy",
    };
  const objects = new Map(),
    tasks = [];
  let emails = 0;
  t.mock.method(globalThis, "fetch", async (req, init) => {
    assert.equal(init.redirect, "manual");
    if (typeof req === "string") {
      assert.equal(req, "https://api.brevo.com/v3/smtp/email");
      emails++;
      return new Response("ok");
    }
    assert(req.headers.get("authorization").startsWith("AWS4-HMAC-SHA256"));
    if (req.method === "PUT") {
      objects.set(req.url, await req.text());
      return new Response("ok");
    }
    return new Response(objects.get(req.url));
  });
  const call = (path, key, data, extra = {}) => {
    const body = JSON.stringify(data);
    return worker.fetch(
      new Request("https://example.org/" + path, {
        method: body ? "POST" : "GET",
        headers: {
          Authorization: "Bearer " + key,
          ...(body
            ? { "content-length": String(Buffer.byteLength(body)) }
            : {}),
          ...extra,
        },
        body,
      }),
      env,
      { waitUntil: (p) => tasks.push(p) },
    );
  };
  const { owner, writer, proof } = await (
    await call("admin/enroll", admin, { email: "a@example.org" })
  ).json();
  const key = secret(),
    read = secret(),
    rows = [{ name: "测试" }],
    box = await seal(rows, key);
  assert.equal((await call("publish", read, { read, box })).status, 403);
  assert.equal((await call("publish", writer, { read, box })).status, 201);
  assert.equal((await call("publish", writer, { read, box })).status, 429);
  assert.equal((await call("latest", secret())).status, 404);
  const linkKey = secret(),
    linkToken = secret(),
    expires = Math.floor(Date.now() / 1000) + 120;
  const link = {
    token: linkToken,
    expires,
    read,
    box: await seal(key + "." + read, linkKey),
  };
  assert.equal((await call("pair", read, link)).status, 403);
  assert.equal(
    (await call("pair", writer, { ...link, expires: 1 })).status,
    400,
  );
  assert.equal((await call("pair", writer, link)).status, 201);
  assert.equal((await call("pair", writer, link)).status, 409);
  assert.equal((await call("pair", secret())).status, 204);
  assert.equal(
    await open(await (await call("pair", linkToken)).text(), linkKey),
    key + "." + read,
  );
  assert.equal((await call("pair", linkToken)).status, 204);
  const res = await call("latest", read);
  assert.deepEqual(await open(await res.text(), key), rows);
  await assert.rejects(open(box, secret()));
  assert.equal(
    (
      await call("latest", read, undefined, {
        "if-none-match": res.headers.get("ETag"),
      })
    ).status,
    304,
  );
  assert.equal(
    (await call("admin/grant", writer, { owner, proof })).status,
    403,
  );
  const grant = await (
    await call("admin/grant", admin, { owner, proof })
  ).text();
  assert.equal(await (await call("restore", grant)).text(), box);
  assert.equal((await call("restore", grant)).status, 403);
  const expired = await (
    await call("admin/grant", admin, { owner, proof })
  ).text();
  db.exec("UPDATE grants SET expires=1");
  assert.equal((await call("restore", expired)).status, 403);
  for (let i = 0; i < 6; i++)
    assert.equal(
      (await call("admin/grant", admin, { owner, proof: secret() })).status,
      i === 5 ? 429 : 403,
    );
  await Promise.all(tasks);
  assert.equal(emails, 1);
  db.exec("UPDATE snapshots SET created=1");
  assert.equal((await call("latest", read)).status, 200);
  await worker.scheduled({}, env);
  assert.equal(db.prepare("SELECT count(*) n FROM snapshots").get().n, 1);
  const archive = { owner, folder: "00123456" };
  const legacy = "backups/" + owner + "/old.bin";
  const base = "https://s3.cn-east-1.qiniucs.com/test-bucket/";
  objects.set(base + legacy, box);
  db.prepare("UPDATE snapshots SET payload=?").run(legacy);
  assert.equal((await call("admin/archive", writer, archive)).status, 403);
  const plan = await (await call("admin/archive", admin, archive)).json();
  assert.equal(plan.target, "backups/00123456/1970-01-01_08-00-01_课表_1.bin");
  assert.equal((await call("admin/archive", admin, {...archive, version: 2})).status, 409);
  assert.equal((await call("admin/archive", admin, {...archive, version: 1})).status, 200);
  assert.equal((await call("admin/archive", admin, archive)).status, 204);
  assert.equal(objects.get(base + legacy), box);
  assert.equal(await (await call("latest", read)).text(), box);
  for (const studentId of ["../bad", "1234", 12345, "1".repeat(21), null])
    assert.equal((await call("publish", writer, {read, box, studentId})).status, 400);
  for (const [studentId, expected] of [[undefined, "00123456"], ["202612345", "202612345"], [undefined, "202612345"]]) {
    db.exec("UPDATE accounts SET last_upload=0");
    assert.equal((await call("publish", writer, {read, box, studentId})).status, 201);
    const path = db.prepare("SELECT payload FROM snapshots ORDER BY version DESC LIMIT 1").get().payload;
    assert.ok(path.startsWith("backups/" + expected + "/"));
    assert.match(path, /^backups\/(00123456|202612345)\/\d{4}-\d\d-\d\d_\d\d-\d\d-\d\d_课表_1.bin$/);
    if (studentId) assert.ok(path.startsWith("backups/" + studentId + "/"));
    assert.equal(await (await call("latest", read)).text(), box);
  }
  db.close();
});
