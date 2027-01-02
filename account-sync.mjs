import { plannerPort, receivePlanner } from "./planner-sync.mjs";
import { seal, open } from "./vault.mjs";
const utf8 = new TextEncoder(),
  encode = (b) => btoa(String.fromCharCode(...new Uint8Array(b)));
const hash = async (s) =>
  encode(await crypto.subtle.digest("SHA-256", utf8.encode(s)));
export async function deriveKeys(account, password) {
  if (!account.trim() || !password) throw Error("请先登录教务");
  const pwd = await crypto.subtle.importKey(
    "raw",
    utf8.encode(password),
    "PBKDF2",
    false,
    ["deriveBits"],
  );
  const master = await crypto.subtle.deriveBits(
    {
      name: "PBKDF2",
      hash: "SHA-256",
      iterations: 600000,
      salt: utf8.encode("cuc-sync-v2:" + account.trim()),
    },
    pwd,
    256,
  );
  const hmac = await crypto.subtle.importKey(
    "raw",
    master,
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const derive = async (label) =>
    encode(await crypto.subtle.sign("HMAC", hmac, utf8.encode(label)));
  return {
    token: await derive("access-v2"),
    key: await derive("encryption-v2"),
  };
}

function scheduleChannel(term) {
  const match = /^((?:19|20)\d\d)-((?:19|20)\d\d)-[12]$/.exec(term);
  if (!match || Number(match[2]) !== Number(match[1]) + 1)
    throw Error("未识别学期，已保留本机课表");
  return "schedule-" + term;
}

export function accountSync({
  endpoint,
  read,
  apply,
  notice,
  planner,
  replacePlanner,
  selectPlanner,
}) {
  const $ = (id) => document.getElementById(id);
  let session,
    busy = false,
    again = false,
    delay,
    conflict,
    generation = 0;
  const sessionKey = "cuc.sync2.session";
  const random = () => crypto.randomUUID().replaceAll("-", "");
  const current = (s) =>
    session === s &&
    read().owner === s.owner &&
    JSON.parse(localStorage.cucSchedule || "{}").sync2?.owner === s.owner;
  function message(text) {
    $("syncMessage").textContent = text;
    notice(text);
  }
  async function call(s, path, data) {
    const controller = new AbortController(),
      timer = setTimeout(() => controller.abort(), 15000);
    try {
      const r = await fetch(endpoint + "/v2/" + path, {
        method: data ? "POST" : "GET",
        credentials: "omit",
        redirect: "error",
        cache: "no-store",
        signal: controller.signal,
        headers: {
          Authorization: "Bearer " + s.token,
          "X-Device": s.device,
          "Content-Type": "application/json",
        },
        ...(data ? { body: JSON.stringify(data) } : {}),
      });
      if (!r.ok) {
        if ((r.status === 401 || r.status === 403) && session === s) {
          stop();
          message("账号同步未获授权，已停止同步，本机数据保留。");
        }
        const why =
          {
            403: "设备已移除或尚未获授权",
            409: "版本冲突，请重新检查",
            413: "课表容量超限",
            429: "请求频繁，请稍后再试",
          }[r.status] || "云端请求未完成";
        throw Error(
          why +
            " · " +
            r.status +
            " · " +
            (r.headers.get("X-Request-Id") || "-"),
        );
      }
      return await r.json();
    } finally {
      clearTimeout(timer);
    }
  }
  async function decode(s, r, scope) {
    const item = await open(r.box, s.key);
    if (
      item.scope !== scope ||
      item.version !== r.version ||
      (scope.startsWith("schedule-") &&
        (!item.data?.rows?.length || scope !== scheduleChannel(item.data.term)))
    )
      throw Error("无法校验云端版本");
    return item.data;
  }
  async function sync(choice, restore) {
    const s = session;
    if (!s || !current(s)) return;
    if (busy) {
      again = true;
      return;
    }
    busy = true;
    const start = read(),
      snapshot = JSON.stringify(start);
    const valid = () =>
      current(s) &&
      JSON.stringify(read()) === snapshot &&
      JSON.stringify(JSON.parse(localStorage.cucSchedule).rows) ===
        JSON.stringify(start.rows);
    try {
      const channel = scheduleChannel(start.term);
      if (!s.registered) {
        await call(s, "devices", { platform: "web" });
        if (!valid()) return;
        s.registered = true;
      }
      const latest = await call(s, channel);
      const local = { term: start.term, start: start.start, rows: start.rows };
      const digest = await hash(JSON.stringify(local));
      let value = latest.version ? await decode(s, latest, channel) : null;
      // Legacy versions belong to a different stream.
      const base = start.channel === channel ? start.version : 0;
      if (!valid()) return;
      if (latest.version < base) throw Error("云端版本倒退，已暂停写入");
      const dirty = base > 0 ? start.digest !== digest : start.edited;
      const equal = value && JSON.stringify(value) === JSON.stringify(local);
      if (
        choice &&
        (!conflict ||
          conflict.version !== latest.version ||
          conflict.digest !== digest)
      )
        throw Error("版本变化，请重新核对");
      if (!choice && !equal && dirty && latest.version !== base) {
        conflict = { version: latest.version, digest };
        $("resolveSync").hidden = false;
        message("两端均已修改，本机未覆盖云端。请在我的数据中选择版本。");
        return;
      }
      let version = latest.version;
      const write =
        !version ||
        choice === "local" ||
        (!choice && dirty && latest.version === base && !equal);
      if (restore) {
        if (dirty || restore.expected !== latest.version)
          throw Error("请先同步当前修改");
        const old = await call(s, channel + "/" + restore.version);
        if (old.version !== restore.version) throw Error("历史版本已变化");
        value = await decode(s, old, channel);
      } else if (write) value = local;
      if (write || restore) {
        const box = await seal(
          { scope: channel, version: version + 1, data: value },
          s.key,
        );
        if (!valid()) return;
        const result = await call(s, channel, { base: version, box });
        if (result.version !== version + 1) throw Error("版本校验失败");
        version++;
      }
      const stored = await hash(JSON.stringify(value));
      if (!valid()) {
        again = true;
        return;
      }
      if (version !== base || digest !== stored || start.edited)
        apply(value.rows, {
          channel,
          term: value.term,
          start: value.start,
          owner: s.owner,
          version,
          digest: stored,
          edited: false,
        });
      conflict = null;
      $("resolveSync").hidden = true;
      await extras(s);
      message(
        (write ? "已加密备份" : restore ? "已恢复" : "已同步") +
          " · 第 " +
          version +
          " 版",
      );
    } catch (e) {
      if (session === s)
        message(
          (e.message.includes(" · ") ? e.message : "同步未完成，保留本机课表") +
            "，请稍后检查",
        );
    } finally {
      busy = false;
      if (again) {
        again = false;
        schedule();
      }
    }
  }
  const scopes = { tasks: "待办", exams: "个人考试", preferences: "个人设置" };
  const optionKey = (s, k) => "cuc.sync2." + s.owner + "." + k;
  function options(s) {
    const list = $("syncOptions");
    list.replaceChildren();
    for (const [k, label] of Object.entries(scopes)) {
      const line = document.createElement("div"),
        b = document.createElement("button"),
        msg = document.createElement("span");
      b.textContent =
        (localStorage.getItem(optionKey(s, k) + ".on") ? "暂停" : "开启") +
        label;
      b.onclick = () => {
        if (!current(s)) return;
        const key = optionKey(s, k) + ".on";
        if (localStorage.getItem(key)) localStorage.removeItem(key);
        else localStorage.setItem(key, "1");
        options(s);
        schedule();
      };
      msg.id = "status-" + k;
      line.append(b, msg);
      list.append(line);
    }
  }
  async function extras(s) {
    for (const k of Object.keys(scopes)) {
      const key = optionKey(s, k);
      if (!current(s) || !localStorage.getItem(key + ".on")) continue;
      const label = $("status-" + k);
      try {
        const anchor = JSON.parse(localStorage.getItem(key) || "{}");
        const source = planner();
        if (source.items.some((x) => !x.uid)) {
          replacePlanner(source);
          return;
        }
        const local = plannerPort(k, source, anchor.data);
        const digest = await hash(JSON.stringify(local));
        const latest = await call(s, k);
        let version = latest.version;
        const before = JSON.stringify(source);
        const valid = () =>
          current(s) &&
          localStorage.getItem(key + ".on") &&
          JSON.stringify(planner()) === before;
        if (!valid()) return;
        const previous = anchor.version || 0;
        const fresh =
          k === "tasks"
            ? !local.items.length
            : k === "exams"
              ? !local.manual.length
              : source.theme === "朱红";
        const changed = previous ? digest !== anchor.digest : !fresh;
        if (version < previous) throw Error();
        if (version === previous && version && !changed) {
          label.textContent = "已同步";
          continue;
        }
        let data = version ? await decode(s, latest, k) : null;
        if (!valid()) return;
        if (
          changed &&
          version !== previous &&
          JSON.stringify(local) !== JSON.stringify(data)
        ) {
          label.textContent = "两端均已修改，请核对。";
          for (const prefer of ["本机", "云端"]) {
            const button = document.createElement("button");
            button.textContent = "选" + prefer;
            button.onclick = async () => {
              if (
                !valid() ||
                !confirm("确认使用" + prefer + "内容替换另一端？")
              )
                return;
              if (prefer === "云端")
                replacePlanner(receivePlanner(k, source, data));
              const projected = plannerPort(
                k,
                receivePlanner(k, source, data),
                data,
              );
              localStorage.setItem(
                key,
                JSON.stringify({
                  version,
                  digest: await hash(JSON.stringify(projected)),
                  data,
                }),
              );
              schedule();
            };
            label.append(button);
          }
          continue;
        }
        if (!version || (changed && previous === version)) {
          const box = await seal(
            { scope: k, version: version + 1, data: local },
            s.key,
          );
          if (!valid()) return;
          const res = await call(s, k, { base: version, box });
          if (res.version !== version + 1 || !valid()) throw Error();
          data = local;
          version++;
        } else replacePlanner(receivePlanner(k, source, data));
        const next = await hash(
          JSON.stringify(plannerPort(k, planner(), data)),
        );
        localStorage.setItem(
          key,
          JSON.stringify({ version, digest: next, data }),
        );
        label.textContent = "已同步";
      } catch {
        label.textContent = "未完成，保留本机数据";
      }
    }
  }
  async function devices(remove) {
    const s = session;
    if (!s) return;
    try {
      const result = remove
        ? await call(s, "devices/revoke", { device: remove })
        : await call(s, "devices");
      if (!current(s)) return;
      const panel = $("deviceList");
      panel.replaceChildren();
      for (const d of result.devices) {
        const b = document.createElement("button");
        b.textContent =
          d.platform +
          " · " +
          d.device.slice(0, 6) +
          (d.device === s.device ? "（本机）" : " · 移除");
        b.disabled = d.device === s.device;
        b.onclick = () => {
          if (current(s) && confirm("移除该设备的同步权限？"))
            devices(d.device);
        };
        panel.append(b);
      }
    } catch {
      message("设备列表更新失败");
    }
  }
  $("syncDevices").onclick = () => devices();
  function schedule() {
    if (!session) return;
    clearTimeout(delay);
    delay = setTimeout(() => sync(), 1500);
  }
  function stop() {
    generation++;
    session = null;
    conflict = null;
    sessionStorage.removeItem(sessionKey);
    clearTimeout(delay);
    $("deviceList").replaceChildren();
    $("syncVersions").replaceChildren();
    $("accountSync").hidden = true;
    $("resolveSync").hidden = true;
  }
  async function login(credentials, data) {
    scheduleChannel(data.term);
    const epoch = ++generation;
    const keys = await deriveKeys(credentials.account, credentials.password);
    const owner = await hash(keys.token);
    if (epoch !== generation) return;
    const device = localStorage.getItem("cuc.sync2.device") || random();
    localStorage.setItem("cuc.sync2.device", device);
    const s = { ...keys, owner, device };
    const existing = read();
    const switching = existing.owner === owner && existing.rows?.length &&
      existing.term !== data.term;
    if (switching && existing.edited)
      throw Error("本机还有未同步的课表修改，已取消切换学期");
    if (switching && !confirm("教务返回 " + data.term + "，切换到该学期？原学期的云端记录会保留。"))
      throw Error("已保留本机课表");
    stop();
    if (switching || existing.owner !== owner || !existing.rows?.length) {
      apply(data.rows, {
        owner,
        version: 0,
        start: data.start,
        term: data.term,
        edited: false,
      });
    }
    selectPlanner(owner);
    session = s;
    options(s);
    sessionStorage.setItem(sessionKey, JSON.stringify(s));
    $("accountSync").hidden = false;
    await sync();
  }
  $("checkSync").onclick = () => sync();
  for (const option of ["local", "cloud"]) {
    $(option + "Sync").onclick = () => {
      if (
        confirm(
          option === "local"
            ? "将本机课表作为新版本上传？"
            : "用云端课表替换本机修改？",
        )
      )
        sync(option);
    };
  }
  $("historySync").onclick = async () => {
    const s = session,
      panel = $("syncVersions");
    if (!s) return;
    try {
      const channel = scheduleChannel(read().term);
      const { history } = await call(s, channel + "/history");
      if (!current(s) || channel !== scheduleChannel(read().term)) return;
      panel.replaceChildren();
      for (const row of history) {
        const button = document.createElement("button");
        button.textContent =
          "恢复第 " +
          row.version +
          " 版 · " +
          new Date(row.stamp).toLocaleString();
        button.onclick = () => {
          if (current(s) && channel === scheduleChannel(read().term) && confirm("恢复为新版本并同步到其他设备？"))
            sync(null, { version: row.version, expected: history[0].version });
        };
        panel.append(button);
      }
    } catch {
      message("读取历史失败");
    }
  };
  $("logoutSync").onclick = () => {
    stop();
    message("已退出云同步，本机课表保留");
  };
  if (endpoint) {
    try {
      const saved = JSON.parse(sessionStorage.getItem(sessionKey) || "null");
      if (saved && saved.owner === read().owner) {
        session = saved;
        options(saved);
        $("accountSync").hidden = false;
        schedule();
      }
    } catch {
      stop();
    }
    window.addEventListener("storage", (event) => {
      if (!session || event.key !== "cucSchedule") return;
      stop();
      message("另一窗口更改了课表，请刷新后再登录。");
    });
    for (const type of ["online", "pageshow"])
      window.addEventListener(type, schedule);
    document.addEventListener("visibilitychange", () => {
      if (!document.hidden) schedule();
    });
    setInterval(() => {
      if (!document.hidden) schedule();
    }, 180000);
  }
  return { login, stop, schedule, active: () => !!session };
}
