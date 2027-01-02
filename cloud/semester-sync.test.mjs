import test from "node:test";
import assert from "node:assert/strict";
import { accountSync } from "../pwa/account-sync.mjs";
import { fixture } from "./sync-fixture.mjs";
import { syncRequest } from "./sync-worker.mjs";

test("web login, term isolation, conflict protection and history", async (t) => {
  const db = fixture(), elements = {}, paths = [];
  const element = () => ({
    children: [],
    append(...items) { this.children.push(...items); },
    replaceChildren() { this.children = []; },
  });
  const storage = () => ({
    getItem(k) { return this[k]; },
    setItem(k,v) { this[k] = v; },
    removeItem(k) { delete this[k]; },
  });
  const globals = {
    document: {
      getElementById: id => elements[id] ??= element(),
      createElement: element,
    },
    localStorage: storage(), sessionStorage: storage(), confirm: () => true,
    fetch: (url, init) => {
      paths.push(url);
      return syncRequest(new Request("https://example.org"+url,init), db);
    },
  };
  for (const [k,v] of Object.entries(globals)) {
    const prior = Object.getOwnPropertyDescriptor(globalThis,k);
    Object.defineProperty(globalThis,k,{configurable:true,value:v});
    t.after(() => prior ? Object.defineProperty(globalThis,k,prior) : delete globalThis[k]);
  }
  let state = {};
  const apply = (rows,sync2) => {
    state = {...sync2,rows};
    localStorage.cucSchedule = JSON.stringify({rows,sync2});
  };
  const sync = accountSync({endpoint:"", read:()=>state, apply,
    notice:()=>{}, selectPlanner:()=>{}});
  const first = {term:"2026-2027-1",start:"2026-09-07",rows:[{name:"秋"}]};
  const second = {term:"2026-2027-2",start:"2027-02-22",rows:[{name:"春"}]};
  const login = data => sync.login({account:"fixture",password:"fixture"},data);
  await login(first);
  assert.equal(state.version,1,elements.syncMessage.textContent);
  const {rows, ...meta} = state;
  apply([{name:"更新"}],{...meta, edited:true});
  await assert.rejects(login(second),/未同步/);
  await login(first);
  assert.equal(state.version,2);
  apply(rows,meta);
  await login(first);
  assert.equal(state.rows[0].name,"更新");
  assert.equal(elements.resolveSync.hidden,true);
  await login(second);
  assert.equal(state.version,1);
  assert.deepEqual(state.rows,second.rows);
  await login(first);
  assert.equal(state.version,2);
  await elements.historySync.onclick();
  const versions = elements.syncVersions.children;
  assert.equal(versions.length,2);
  versions[1].onclick();
  for(let i=0;i<100 && state.version!==3;i++) await new Promise(r=>setTimeout(r,5));
  assert.equal(state.version,3);
  assert.deepEqual(state.rows,first.rows);
  await login(second);
  assert.equal(state.version,1);
  const count = paths.length;
  await assert.rejects(login({...first,term:"2026-2028-1"}),/未识别/);
  assert.equal(paths.length,count);
  assert.deepEqual(state.rows,second.rows);
  assert.ok(!paths.includes("/v2/schedule"));
});
