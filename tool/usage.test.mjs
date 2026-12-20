import test from 'node:test';
import assert from 'node:assert/strict';
import { admin, report } from '../website/cloud-functions/_usage/http.mjs';
import { accept, beijingDay, cleanBatch, recentDays } from '../website/cloud-functions/_usage/storage.mjs';

const now = Date.parse('2026-12-19T10:00:00+08:00');
const example = { day: '2026-12-19', id: 'a1'.repeat(16), seconds: 75 };
const expired = { ...example, day: '2026-12-16' };
const origin = 'https://synthetic.invalid';
const ip = '192.0.2.111';
const synthetic = 'test-only-'.repeat(4);
const basic = (key, user = 'admin') => `Basic ${Buffer.from(`${user}:${key}`).toString('base64')}`;

// No SDK, network, real credentials, or real data. Small pages exercise cursor
// handling even with a few installs. Hooks force interleavings and IO failures.
class MemoryBlob {
  records = new Map();
  events = [];
  async event(op, key) {
    this.events.push([op, key]);
    await this.hook?.(op, key);
  }
  async list({ prefix, directories, limit, cursor = '', paginate = true }) {
    await this.event('list', prefix);
    let keys = [...this.records.keys()].filter(k => k.startsWith(prefix) && k > cursor).sort();
    const dirs = new Set();
    if (directories) {
      keys = keys.filter(k => {
        const slash = k.indexOf('/', prefix.length);
        if (slash < 0) return true;
        dirs.add(k.slice(0, slash + 1));
        return false;
      });
    }
    const selected = keys.slice(0, limit ?? (paginate ? keys.length : 2));
    return {
      directories: [...dirs], blobs: selected.map(key => ({ key })),
      cursor: selected.length < keys.length ? selected.at(-1) : undefined,
    };
  }
  async set(key, value, options) {
    await this.event('set', key);
    assert.equal(options.cacheControl, 'private, no-store');
    this.records.set(key, value);
  }
  async setJSON(key, value, options) {
    await this.event('setJSON', key);
    assert.equal(options.onlyIfNew, true);
    if (this.records.has(key)) throw Object.assign(new Error(), { code: 'PRECONDITION_FAILED' });
    this.records.set(key, JSON.stringify(value));
  }
  async get(key, options) {
    await this.event('get', key);
    assert.equal(options.type, 'json');
    return JSON.parse(this.records.get(key) ?? 'null');
  }
  async delete(key) {
    await this.event('delete', key);
    this.records.delete(key);
  }
}

function factory(store) {
  return options => {
    assert.deepEqual(options, { name: 'newclass-usage-v1', consistency: 'strong' });
    return store;
  };
}

function send(store, data, time = now, options = {}) {
  const request = new Request(`${origin}/api/usage`, {
    method: 'POST', body: typeof data === 'string' ? data : JSON.stringify(data),
    headers: { 'content-type': 'application/json; charset=utf-8' }, ...options,
  });
  return report({ request, clientIp: ip }, factory(store), time);
}

function view(store, time, env, authorization, path = '/admin/usage') {
  const request = new Request(origin + path, { headers: authorization ? { authorization } : {} });
  return admin({ request, env, clientIp: ip }, factory(store), time);
}

test('明文 HTTP 不接受上报，也不会提示用户提交管理员密码', async () => {
  const store = new MemoryBlob();
  const request = new Request('http://synthetic.invalid/admin/usage');
  const response = await admin({ request, clientIp: ip }, factory(store), now);
  assert.equal(response.status, 403);
  assert.equal(response.headers.has('www-authenticate'), false);
  const post = new Request('http://synthetic.invalid/api/usage', {
    method: 'POST', body: JSON.stringify(example), headers: { 'content-type': 'application/json' },
  });
  assert.equal((await report({ request: post, clientIp: ip }, factory(store), now)).status, 403);
  assert.equal(store.events.length, 0);
});

test('云函数内部转发仍需认证，外部请求头不能替代平台上下文', async () => {
  const store = new MemoryBlob();
  const request = new Request('http://synthetic.invalid/admin/usage', {
    headers: { 'x-forwarded-proto': 'https' },
  });
  const context = { request, clientIp: ip };
  assert.equal((await admin(context, factory(store), now)).status, 403);
  context.server = { requestId: 'synthetic' };
  assert.equal((await admin(context, factory(store), now)).status, 401);
  assert.equal(store.events.length, 0);
});

async function seed(store, count, day = expired.day) {
  for (let i = 1; i <= count; i++) {
    await accept(store, { day, id: i.toString(16).padStart(32, '0'), seconds: i });
  }
}

test('北京时间按自然日滚动，只收当天及前两天，覆盖跨年与闰日', async () => {
  const before = Date.parse('2026-12-18T15:59:59.999Z');
  assert.equal(beijingDay(before), '2026-12-18');
  assert.equal(beijingDay(before + 1), '2026-12-19');
  assert.equal(beijingDay(Date.parse('2024-03-01T00:00:00+08:00'), 1), '2024-02-29');
  const store = new MemoryBlob();
  assert.equal((await send(store, expired, before)).status, 204);
  assert.equal((await send(store, expired, before + 1)).status, 400);
  assert.equal((await send(store, example, before)).status, 400);
  for (const [day, seconds] of [['2026-12-19', 0], ['2026-12-18', 1], ['2026-12-17', 86400]]) {
    assert.equal((await send(store, { ...example, day, seconds }, before + 1)).status, 204);
  }
  const time = Date.parse('2027-01-01T00:00:00+08:00');
  assert.equal((await send(store, { ...example, day: '2026-12-30' }, time)).status, 204);
});

test('严格拒绝方法、类型、超长流、错误 UTF-8、重复键、隐私字段与非法值，不访问 Blob', async () => {
  const store = new MemoryBlob();
  const invalid = [null, true, [], {}, '[', { ...example, account: 'synthetic' },
    { ...example, id: undefined }, { ...example, day: ['2026-12-19'] },
    { ...example, day: '2026-02-30' }, { ...example, day: '2026-12-20' },
    { ...example, day: '2026-12-019' }, { ...example, day: '2026-12-16' },
    ...['A'.repeat(32), 'g'.repeat(32), '0'.repeat(31), '0'.repeat(33), [example.id], null].map(id => ({ ...example, id })),
    ...[null, true, -1, 0.5, 86401, '10', []].map(seconds => ({ ...example, seconds })),
    JSON.stringify(example).replace('75', '75.000000000000000001'),
    JSON.stringify(example).replace('75', '1e999'),
    JSON.stringify(example).replace('{', '{"id":"different",'),
    JSON.stringify(example).replace('{', '{"\\u0069d":"different",'),
  ];
  for (const body of invalid) assert.equal((await send(store, body)).status, 400, JSON.stringify(body));
  assert.equal((await send(store, '', now, { body: new Uint8Array([0xff]) })).status, 400);
  assert.equal((await send(store, ' '.repeat(513))).status, 413);
  for (const [header, value, expected] of [['content-length', '513', 413], ['content-type', 'text/plain', 415],
    ['content-type', 'application/json; charset=gbk', 415], ['content-encoding', 'gzip', 415]]) {
    const headers = { 'content-type': 'application/json', [header]: value };
    assert.equal((await send(store, example, now, { headers })).status, expected);
  }
  const wrongMethod = await send(store, '', now, { method: 'GET', body: undefined });
  assert.equal(wrongMethod.status, 405);
  assert.equal(wrongMethod.headers.get('allow'), 'POST');
  assert.deepEqual(store.events, []);
});

test('并发与乱序取每日最大值，重试不累加，读取跨页，无原始 ID 和 IP', async () => {
  const store = new MemoryBlob();
  const time = now + 60_000;
  const seconds = [100, 450, 0, 30, 450, 300, 299, 300];
  const responses = await Promise.all(seconds.map(value => send(store, { ...example, seconds: value }, time)));
  assert.ok(responses.every(r => r.status === 204));
  assert.equal((await send(store, example, time)).status, 204);
  const other = { ...example, id: 'b'.repeat(32), seconds: 0 };
  await send(store, other, time);
  await send(store, { ...example, day: '2026-12-18' }, time);
  const rows = await recentDays(store, time);
  assert.equal(rows.length, 30);
  assert.deepEqual(rows[0], { day: example.day, active: 2, seconds: 450 });
  assert.deepEqual(rows[1], { day: '2026-12-18', active: 1, seconds: 75 });
  assert.deepEqual(rows[29], { day: '2026-11-20', active: 0, seconds: 0 });
  const saved = JSON.stringify([...store.records]);
  for (const value of [example.id, other.id, ip]) assert.ok(!saved.includes(value));
});

test('较低写入延后完成，删除旧值失败，仍不回退；顺序更新仅保留最新值', async () => {
  const store = new MemoryBlob();
  await accept(store, example);
  for (let seconds = 76; seconds <= 100; seconds++) await accept(store, { ...example, seconds });
  assert.equal(store.records.size, 1);
  let release;
  const wait = new Promise(resolve => { release = resolve; });
  store.hook = async (op, key) => {
    if (op === 'set' && key.endsWith('-00150')) await wait;
    if (op === 'delete') throw new Error('transient');
  };
  const delayed = accept(store, { ...example, seconds: 150 });
  await accept(store, { ...example, seconds: 300 });
  release();
  await delayed;
  assert.deepEqual((await recentDays(store, now))[0], { day: example.day, active: 1, seconds: 300 });
});

test('写入失败不返回成功，异常和请求内容不回显', async () => {
  const store = new MemoryBlob();
  store.hook = op => { if (op === 'set') throw new Error('synthetic private info'); };
  const response = await send(store, example, now + 120_000);
  assert.equal(response.status, 503);
  assert.equal(await response.text(), '');
  assert.equal(store.records.size, 0);
  const unavailable = await report({ request: new Request(`${origin}/api/usage`, {
    method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(example),
  }) }, () => { throw new Error('unavailable'); }, now + 120_000);
  assert.equal(unavailable.status, 503);
});

test('按 ID 和来源限流，轮换 ID 或伪造转发头不能绕过同实例来源上限', async () => {
  const store = new MemoryBlob();
  const time = now + 180_000;
  for (let i = 0; i < 15; i++) assert.equal((await send(store, example, time)).status, 204);
  const denied = await send(store, example, time);
  assert.equal(denied.status, 429);
  assert.equal(denied.headers.get('retry-after'), '60');
  for (let i = 16; i < 120; i++) {
    const data = { ...example, id: i.toString(16).padStart(32, '0') };
    assert.equal((await send(store, data, time)).status, 204);
  }
  const headers = { 'x-forwarded-for': '203.0.113.9', 'content-type': 'application/json' };
  assert.equal((await send(store, { ...example, id: 'c'.repeat(32) }, time, { headers })).status, 429);
  assert.equal((await send(store, example, time + 60_000)).status, 204);
});

test('跨午夜预留在途时间，先汇总再分批删，保留长期每日汇总和可补发明细', async () => {
  const store = new MemoryBlob();
  await seed(store, 7);
  await accept(store, { ...example, day: '2026-12-17' });
  const start = Date.parse('2026-12-19T00:00:00+08:00');
  assert.equal(await cleanBatch(store, start + 299999, 3), false);
  assert.equal(store.records.size, 8);
  assert.equal(await cleanBatch(store, start + 300000, 3), true);
  const row = { day: expired.day, active: 7, seconds: 28 };
  assert.deepEqual((await recentDays(store, now))[3], row);
  assert.equal(store.records.size, 6);
  assert.equal(await cleanBatch(store, now, 3), true);
  assert.equal(await cleanBatch(store, now, 3), false);
  assert.equal(store.records.size, 2);
  assert.deepEqual((await recentDays(store, now))[3], row);
  await cleanBatch(store, now + 90 * 86400000, 3);
  assert.deepEqual(JSON.parse(store.records.get(`daily/${expired.day}.json`)), row);
  assert.ok([...store.records.keys()].every(key => key.startsWith('daily/')));
});

test('归档写入失败或读回异常均保留明细，删除中断可恢复', async () => {
  const store = new MemoryBlob();
  await seed(store, 6);
  store.hook = op => { if (op === 'setJSON') throw new Error('unavailable'); };
  await assert.rejects(cleanBatch(store, now, 6));
  assert.equal(store.records.size, 6);
  store.hook = (op, key) => {
    if (op === 'get' && store.records.has(key)) throw new Error('unconfirmed');
  };
  await assert.rejects(cleanBatch(store, now, 6));
  assert.equal(store.records.size, 7);
  let attempts = 0;
  store.hook = op => { if (op === 'delete' && ++attempts === 2) throw new Error('interrupted'); };
  await assert.rejects(cleanBatch(store, now, 6));
  store.hook = undefined;
  await cleanBatch(store, now, 6);
  assert.equal(store.records.size, 1);
  assert.deepEqual((await recentDays(store, now))[3], { day: expired.day, active: 6, seconds: 21 });
});

test('并发归档与跨页扫描交错，查询和后完成的任务均采用已确认的完整汇总', async () => {
  const store = new MemoryBlob();
  await seed(store, 9);
  await Promise.all([cleanBatch(store, now, 2), cleanBatch(store, now, 2)]);
  assert.deepEqual((await recentDays(store, now))[3], { day: expired.day, active: 9, seconds: 45 });
  for (const operation of [recentDays, cleanBatch]) {
    const race = new MemoryBlob();
    await seed(race, 9);
    let page = 0;
    race.hook = async (op, key) => {
      if (op === 'list' && key === `detail/${expired.day}/` && ++page === 2) {
        race.hook = undefined;
        await cleanBatch(race, now, 20);
      }
    };
    const result = await operation(race, now, 20);
    const expected = { day: expired.day, active: 9, seconds: 45 };
    if (operation === recentDays) assert.deepEqual(result[3], expected);
    assert.equal(race.records.size, 1);
    assert.deepEqual(JSON.parse([...race.records.values()][0]), expected);
  }
});

test('正常上报触发过期归档，归档暂不可用不影响已接收数据，管理页可继续清理', async () => {
  const time = now + 86_400_000;
  const store = new MemoryBlob();
  await seed(store, 5);
  await seed(store, 4, '2026-12-15');
  assert.equal((await send(store, example, time)).status, 204);
  assert.deepEqual(JSON.parse(store.records.get('daily/2026-12-15.json')), {
    day: '2026-12-15', active: 4, seconds: 10,
  });
  store.hook = op => { if (op === 'setJSON') throw new Error('synthetic storage error'); };
  assert.equal((await send(store, { ...example, seconds: 90 }, time + 60_000)).status, 204);
  const env = { USAGE_ADMIN_KEY: synthetic };
  const warning = await view(store, time, env, basic(synthetic));
  assert.equal(warning.status, 200);
  assert.match(await warning.text(), /归档清理未完成/);
  assert.equal((await recentDays(store, time))[1].seconds, 90);
  store.hook = undefined;
  const recovered = await view(store, time, env, basic(synthetic));
  assert.doesNotMatch(await recovered.text(), /归档清理未完成/);
  assert.ok(store.records.has('daily/2026-12-16.json'));
  assert.equal(store.records.size, 3);
});

test('清理时拒绝异常汇总，管理页不返回损坏的数据', async () => {
  const store = new MemoryBlob();
  await seed(store, 2);
  store.records.set('daily/2026-12-16.json', JSON.stringify({ day: expired.day, active: 1, seconds: 86401 }));
  await assert.rejects(cleanBatch(store, now, 3));
  assert.equal(store.records.size, 3);
  const response = await view(store, now, { USAGE_ADMIN_KEY: synthetic }, basic(synthetic));
  assert.equal(response.status, 503);
  assert.equal(await response.text(), '');
});

test('管理员密钥仅来自 context.env，缺失、错误、过短、URL 参数均拒绝且不读取数据', async () => {
  const store = new MemoryBlob();
  const time = now + 300_000;
  const env = { USAGE_ADMIN_KEY: synthetic };
  for (const [config, header] of [[undefined, basic(synthetic)], [{}, basic(synthetic)],
    [{ USAGE_ADMIN_KEY: 'short' }, basic('short')], [env, undefined], [env, basic('wrong')],
    [env, basic(synthetic, 'other')], [env, `Bearer ${synthetic}`]]) {
    const response = await view(store, time, config, header, `/admin/usage?key=${synthetic}`);
    assert.equal(response.status, 401);
    assert.match(response.headers.get('www-authenticate'), /^Basic/);
    assert.match(response.headers.get('cache-control'), /no-store/);
    assert.equal(await response.text(), '');
  }
  for (let i = 0; i < 5; i++) await view(store, time, env);
  assert.equal((await view(store, time, env, basic(synthetic))).status, 429);
  assert.deepEqual(store.events, []);
});

test('仅授权页面显示今日、7/30 天的安装日与时长，不输出密钥、明细或外站资源', async () => {
  const store = new MemoryBlob();
  const time = now + 360_000;
  await accept(store, { ...example, seconds: 60 });
  await accept(store, { ...example, day: beijingDay(now, 6), seconds: 180 });
  await accept(store, { ...example, day: beijingDay(now, 7), seconds: 300 });
  await accept(store, { ...example, day: beijingDay(now, 30), seconds: 999 });
  const response = await view(store, time, { USAGE_ADMIN_KEY: synthetic }, basic(synthetic));
  assert.equal(response.status, 200);
  assert.match(response.headers.get('cache-control'), /no-store/);
  assert.match(response.headers.get('content-security-policy'), /frame-ancestors 'none'/);
  const html = await response.text();
  assert.match(html, /今日[\s\S]*?class="number">1</);
  assert.match(html, /近 7 天[\s\S]*?class="number">0.29<[\s\S]*?平均时长<\/dt><dd>2 分 0 秒<[\s\S]*?总时长<\/dt><dd>4 分 0 秒</);
  assert.match(html, /近 30 天[\s\S]*?class="number">0.1<[\s\S]*?平均时长<\/dt><dd>3 分 0 秒<[\s\S]*?总时长<\/dt><dd>9 分 0 秒</);
  assert.match(html, /无法推算实名用户数或跨日独立安装数/);
  assert.equal(html.match(/scope="row"/g).length, 30);
  for (const text of [example.id, synthetic, ip, 'https://', '<script', 'detail/', '2026-11-19']) {
    assert.ok(!html.includes(text));
  }
});
