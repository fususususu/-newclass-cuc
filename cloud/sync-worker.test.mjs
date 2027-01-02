import { test } from "node:test";
import assert from "node:assert/strict";
import { fixture } from "./sync-fixture.mjs";
import { secret, seal, open } from "../pwa/vault.mjs";
import { syncRequest } from "./sync-worker.mjs";
test("v2: independent devices, compare-and-append, history and revocation", async () => {
  const env = fixture(),
    auth = secret(),
    k = secret(),
    a = "a".repeat(32),
    b = "b".repeat(32);
  const call = (device, scope, data, token = auth) =>
    syncRequest(
      new Request("https://example.org/v2/" + scope, {
        headers: {
          authorization: "Bearer " + token,
          "x-device": device,
          "content-type": "application/json",
        },
        ...(data ? { method: "POST", body: JSON.stringify(data) } : {}),
      }),
      env,
    );
  const one = await seal([{ name: "Math" }], k),
    two = await seal([{ name: "History" }], k);
  assert.equal((await call(a, "schedule")).status, 403);
  for (const device of [a, b])
    assert.equal(
      (await call(device, "devices", { platform: "web" })).status,
      200,
    );
  assert.equal((await call(a, "schedule", { base: 0, box: one })).status, 201);
  const results = await Promise.all(
    [a, b].map((id) => call(id, "schedule", { base: 1, box: two })),
  );
  assert.deepEqual(results.map((r) => r.status).sort(), [201, 409]);
  assert.equal((await call(b, "schedule", { base: 0, box: one })).status, 409);
  assert.deepEqual(
    await open((await (await call(b, "schedule")).json()).box, k),
    [{ name: "History" }],
  );
  assert.equal((await (await call(b, "schedule/1")).json()).box, one);
  assert.deepEqual(
    (await (await call(a, "schedule/history")).json()).history.map(
      (r) => r.version,
    ),
    [2, 1],
  );
  assert.equal((await (await call(a, "tasks")).json()).version, 0);
  const other = secret();
  await call(b, "devices", { platform: "ios" }, other);
  assert.equal(
    (await (await call(b, "schedule", null, other)).json()).version,
    0,
  );
  assert.equal((await call(a, "devices/revoke", { device: b })).status, 200);
  assert.equal((await call(b, "devices", { platform: "android" })).status, 403);
  assert.equal((await call(b, "schedule")).status, 403);
  assert.equal((await call(b, "schedule", { base: 2, box: one })).status, 403);
  assert.equal((await call(a, "schedule", { base: -1, box: two })).status, 400);
  assert.equal(
    (await call(a, "schedule", { base: 2, box: "x".repeat(512001) })).status,
    413,
  );
});
