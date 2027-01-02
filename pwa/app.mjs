import { accountSync } from "./account-sync.mjs";
import * as deployment from "./config.mjs";
import { setupTools } from "./tools.mjs";
import ICAL from "./ical.mjs";
import { setupLogin } from "./login.mjs";
import { api, localCampus } from "./config.mjs";
import { parse, seal, open, request, secret } from "./vault.mjs";
const $ = (s) => document.querySelector(s),
  dialog = $("dialog"),
  status = $("#status"),
  feedback = $("#feedback");
const day = 86400000,
  iso = (t) => new Date(t).toISOString().slice(0, 10),
  now = () => Date.parse(iso(Date.now() + 28800000));
let focus = now(),
  state = {},
  busy = false,
  generation = 0;
try {
  state = JSON.parse(localStorage.cucSchedule || "{}");
} catch {
  status.textContent = "无法读取本机缓存";
}
const phone =
  /iPhone|iPad|iPod/.test(navigator.userAgent) ||
  (navigator.platform === "MacIntel" && navigator.maxTouchPoints > 1);
$("#guide").hidden = !(
  phone &&
  /Version\/.*Safari/.test(navigator.userAgent) &&
  !/CriOS|FxiOS|EdgiOS|MicroMessenger/.test(navigator.userAgent) &&
  !navigator.standalone &&
  !matchMedia("(display-mode: standalone)").matches
);
$("#cloud").hidden = !api;
const node = (tag, value) => {
  const n = document.createElement(tag);
  n.textContent = value;
  return n;
};
const endpoint = deployment.syncEndpoint || "";
const account = accountSync({
  endpoint,
  selectPlanner:owner=>tools.selectPlanner(owner),
  planner:()=>tools.planner(),
  replacePlanner:data=>tools.replacePlanner(data),
  read: () => ({...state.sync2, rows:state.rows}),
  apply: (rows, meta) => save(rows, "", "", meta),
  notice: text => status.textContent = text,
});
const tools = setupTools({
  connected: () => account.active(),
  onPlanner: () => account.schedule(),
  read: () => ({ state, focus, today: now() }),
  move(t) {
    focus = t;
    render();
  },
  store(rows, t) {
    if (state.code || (localCampus && !account.active())) throw Error("请先使用独立本机课表。");
    if(account.active()){
      save(rows,"","",{...state.sync2,edited:true});
      account.schedule();
    }else save(rows);
    focus = t;
    render();
  },
  localCampus,
});
if(state.sync2?.owner) tools.selectPlanner(state.sync2.owner);
function render() {
  tools.draw();
  const d = new Date(focus),
    monday = focus - ((d.getUTCDay() + 6) % 7) * day;
  $("#month").textContent =
    d.getUTCFullYear() + "年" + (d.getUTCMonth() + 1) + "月";
  const nav = $("nav");
  nav.replaceChildren();
  for (let i = 0; i < 7; i++) {
    let t = monday + i * day,
      b = node("button", "一二三四五六日"[i]);
    b.append(node("b", new Date(t).getUTCDate()));
    b.setAttribute("aria-pressed", String(t === focus));
    b.onclick = () => {
      focus = t;
      render();
    };
    nav.append(b);
  }
  const list = $("#list");
  list.replaceChildren();
  $("#empty").hidden = !!state.rows;
  $("#sync").hidden = !state.code;
  $("#init").hidden = !!state.code;
  $("#full").hidden = $("#share").hidden = !state.code?.split(".")[2];
  $("#publish").hidden =
    !state.rows || (!!state.code && !state.code.split(".")[2]);
  $("#backupLabel").hidden = $("#publish").hidden;
  if (!state.rows) return;
  const courses = state.rows.filter((r) => r.date === iso(focus));
  if (!courses.length) {
    list.append(node("h2", "当天没有课"));
    const next = state.rows.find((r) => r.date > iso(focus)) || state.rows[0];
    const b = node(
      "button",
      (next.date > iso(focus) ? "下一次上课 · " : "回到第一节课 · ") +
        next.date,
    );
    b.onclick = () => {
      focus = Date.parse(next.date);
      render();
    };
    list.append(b);
  }
  for (const c of courses) {
    const el = node("article", ""),
      body = node("div", "");
    body.append(
      node("strong", c.name),
      node("p", [c.room, c.period].filter(Boolean).join(" · ")),
    );
    el.append(node("time", c.time.replace("-", "\n") || "全天"), body);
    tools.editable(el, c);
    list.append(el);
  }
  status.textContent =
    (state.code ? "已配对" : "本机课表") +
    " · 共 " +
    state.rows.length +
    " 次课";
}
function save(rows, code = "", etag = "", sync2) {
  if (
    !Array.isArray(rows) ||
    !rows.length ||
    rows.length > 2500 ||
    !rows.every(
      (r) =>
        /^\d{4}-\d\d-\d\d$/.test(r.date) &&
        Number.isFinite(Date.parse(r.date)) &&
        ["name", "room", "time", "period"].every(
          (k) => typeof r[k] === "string" && r[k].length < 300,
        ),
    )
  )
    throw Error();
  if (state.code !== code || !code) $("#backupStudent").value = "";
  if(!sync2 && account.active())account.stop();
  if(!sync2 && state.sync2?.owner)tools.selectPlanner(null);
  const data = { rows, code, etag, ...(sync2?{sync2}:{}) };
  localStorage.setItem("cucSchedule", JSON.stringify(data));
  state = data;
  generation++;
  render();
}
function calendar(text) {
  const cal = new ICAL.Component(ICAL.parse(text));
  if (cal.name !== "vcalendar") throw Error();
  return cal
    .getAllSubcomponents("vevent")
    .map((event) => {
      const v = (k) => event.getFirstPropertyValue(k),
        start = v("dtstart"),
        end = v("dtend");
      if (!start || !v("summary") || v("rrule")) throw Error();
      const local = (x) =>
        x.zone === ICAL.Timezone.utcTimezone
          ? new Date(x.toUnixTime() * 1000 + 28800000).toISOString()
          : x.toString();
      return {
        date: local(start).slice(0, 10),
        time: start.isDate
          ? ""
          : local(start).slice(11, 16) +
            (end ? "-" + local(end).slice(11, 16) : ""),
        name: v("summary"),
        room: v("location") || "",
        period:
          String(v("description") || "").match(
            /^第 \d+ 周(?: 第[\d-]+节)?/,
          )?.[0] || "",
      };
    })
    .sort((a, b) => (a.date + a.time).localeCompare(b.date + b.time));
}
$("#today").onclick = () => {
  focus = now();
  render();
};
$("#prev").onclick = () => {
  focus -= day * 7;
  render();
};
$("#next").onclick = () => {
  focus += day * 7;
  render();
};
$("#manage").onclick = () => {
  feedback.textContent = "";
  dialog.showModal();
};
$("#close").onclick = () => dialog.close();
dialog.onclose = () => {
  $("#code").value = "";
};
$("#start").onclick = $("#import").onclick = () =>
  $("input[type=file]").click();
$("input[type=file]").onchange = async (e) => {
  const file = e.target.files[0];
  e.target.value = "";
  if (!file) return;
  try {
    if (file.size > 2000000) throw Error();
    const rows = calendar(await file.text());
    if (state.rows && !confirm("替换本机课表并断开配对？")) return;
    save(rows);
    if (!rows.some((r) => r.date === iso(now())))
      focus = Date.parse(
        (rows.find((r) => r.date >= iso(now())) || rows[0]).date,
      );
    render();
    tools.home();
    dialog.close();
  } catch {
    (dialog.open ? feedback : status).textContent =
      "导入失败，请选择协和导出的有效学期日历（不超过 2 MB）。";
  }
};
$("#clear").onclick = () => {
  if (confirm("清除本机课表、学习计划、个性设置和配对信息？")) {
    account.stop();
    if(state.sync2?.owner){
      for(const key of Object.keys(localStorage)){
        if(key.startsWith('cuc.sync2.'+state.sync2.owner+'.'))localStorage.removeItem(key);
      }
    }
    tools.clear();
    tools.selectPlanner(null);
    localStorage.removeItem("cucSchedule");
    generation++;
    state = {};
    $("#backupStudent").value = "";
    status.textContent = "";
    render();
    dialog.close();
  }
};
async function pull(code = state.code, restore = false) {
  if (!code) {
    if (!dialog.open) return;
    feedback.textContent = "请先粘贴配对码。";
    return;
  }
  if (!api || busy) return;
  busy = true;
  const g = generation;
  try {
    const [k, read] = parse(code);
    const result = await request(
      restore ? "/restore" : "/latest",
      read,
      null,
      code === state.code ? state.etag : "",
    );
    if (result) {
      const rows = await open(result.box, k);
      if (g !== generation) return;
      if (
        (restore || code !== state.code) &&
        state.rows &&
        !confirm("使用云端课表替换本机数据？")
      )
        return;
      save(rows, restore ? "" : code, result.etag);
      if (restore || dialog.open) tools.home();
      dialog.close();
    }
    if (g === generation || result)
      status.textContent = "已更新 · " + new Date().toLocaleTimeString("zh-CN");
  } catch {
    if (g === generation)
      (dialog.open ? feedback : status).textContent =
        "未能更新，已保留本机数据。请检查网络或配对码。";
  } finally {
    busy = false;
  }
}
$("#init").onclick = async () => {
  const field = $("#code");
  try {
    const code = [secret(), secret(), field.value.trim()].join(".");
    parse(code);
    if (!state.rows) {
      feedback.textContent = "请先导入学期日历。";
      return;
    }
    await navigator.clipboard.writeText(code);
    field.value = code;
    feedback.textContent =
      "完整配对码已复制，请妥善保存，再点击上传当前课表。不要发送给管理员。";
  } catch {
    feedback.textContent = "请检查邀请码并允许复制。";
  }
};
$("#full").onclick = async () => {
  try {
    await navigator.clipboard.writeText(state.code);
    feedback.textContent = "已复制完整配对码，请勿外传。";
  } catch {
    feedback.textContent = "请允许复制。";
  }
};
$("#pair").onclick = () => pull($("#code").value.trim());
$("#recover").onclick = () => {
  const value = $("#code").value.trim();
  const parts = value.split(".");
  if (
    ![3, 4].includes(parts.length) ||
    !parts.every((x) => /^[A-Za-z0-9+/]{43}=$/.test(x))
  ) {
    feedback.textContent = "请在已保存的配对码末尾加英文句点和一次性凭证。";
    return;
  }
  pull(parts[0] + "." + parts.at(-1), true);
};
$("#share").onclick = async () => {
  try {
    await navigator.clipboard.writeText(
      parse(state.code).slice(0, 2).join("."),
    );
    feedback.textContent = "已复制只读码，请仅在本人设备上粘贴。";
  } catch {
    feedback.textContent = "复制失败，请允许访问剪贴板。";
  }
};
$("#publish").onclick = async () => {
  const studentId = $("#backupStudent").value.trim();
  if (studentId && !/^[0-9]{5,20}$/.test(studentId)) {
    feedback.textContent = "学号须为 5 至 20 位数字。";
    return;
  }
  if (
    busy ||
    !confirm(
      "上传加密课表？备份不会自动删除。请自行保存配对码，丢失密钥无法解密。",
    )
  )
    return;
  busy = true;
  $("#publish").disabled = true;
  feedback.textContent = "正在加密并上传…";
  const g = generation;
  try {
    const code = state.code || $("#code").value.trim();
    const [k, read, write] = parse(code);
    if (!write) throw Error("readonly");
    const result = await request(
      "/publish",
      write,
      JSON.stringify({
        read,
        box: await seal(
          state.rows.map(({ date, time, name, room, period }) => ({
            date,
            time,
            name,
            room,
            period,
          })),
          k,
        ),
        studentId: studentId || undefined,
      }),
    );
    if (g !== generation) return;
    save(state.rows, code, result.etag);
    $("#backupStudent").value = "";
    $("#code").value = code;
    feedback.textContent = "已上传。请保管完整配对码，其他设备可用只读码。";
  } catch (e) {
    feedback.textContent =
      {
        429: "上传间隔为一分钟，请稍后再试。",
        403: "写入权限无效。已绑定过的邀请码请改用原来的完整配对码。",
        413: "加密后的课表超过上传限制，本机数据已保留。",
        502: "云存储暂时不可用，请保留完整配对码，稍后再试。",
        readonly: "只读码不能上传，请使用完整配对码。",
        配对码无效: "请先生成配对码，或粘贴已保存的完整配对码。",
      }[e.message] || "上传失败，请检查网络及写入权限。";
  } finally {
    $("#publish").disabled = false;
    busy = false;
  }
};
$("#sync").onclick = () => pull();
document.addEventListener("visibilitychange", () => {
  if (!document.hidden) pull();
});
window.addEventListener("pageshow", (e) => {
  if (e.persisted) pull();
});
window.addEventListener("online", () => pull());
render();
pull();
if (!localCampus) {
  const { setupImport } = await import("./school.mjs");
  setupImport((rows) => {
    if (state.rows) {
      const fields = ["date", "time", "name", "period", "room"];
      const keys = (items) => items.map(r => JSON.stringify(fields.map(k => r[k]))).sort();
      const prior = keys(state.rows);
      if (prior.length === rows.length && keys(rows).every((k, i) => k === prior[i])) {
        status.textContent = "课表没有变化，已保留本机数据和同步设置。";
        return true;
      }
      const label = items => {
        const days = items.map(r => r.date).sort();
        return days[0] + " 至 " + days.at(-1) + "（" + items.length + " 次课）";
      };
      const warning = state.code
        ? "替换本机课表并断开原先的云端配对？云端数据会保留。"
        : "替换当前本机课表？";
      if (!confirm("本机 " + label(state.rows) + "\n导入 " + label(rows) + "\n" + warning))
        return false;
    }
    save(rows);
    focus = Date.parse(
      (rows.find((r) => r.date >= iso(now())) || rows[0]).date,
    );
    render();
    tools.home();
    return true;
  });
} else {
  $("#solo").onclick = () => $("#signIn").click();
  $("#solo").textContent = "教务账号登录";
  $("#empty p").textContent = "在校园网电脑上登录教务，读取本学期课表。";
}
const windows = await import("./windows.mjs");
if (!localCampus) windows.receive(pull);
setupLogin(async (rows, pc, credentials) => {
  if (!localCampus) return;
  if(endpoint && credentials){
    generation++;
    status.textContent="登录成功，正在检查云端版本…";
    await account.login(credentials,pc);
    focus=Date.parse((state.rows.find(r=>r.date>=iso(now()))||state.rows[0]).date);
    render();
    tools.home();
    return;
  }
  windows.attach(pc, (updated) => {
    save(updated);
    render();
  });
  save(rows);
  focus = Date.parse((rows.find((r) => r.date >= iso(now())) || rows[0]).date);
  render();
  status.textContent = "已从教务系统读取 · " + rows.length + " 次课";
}, pull);
if (!localCampus && "serviceWorker" in navigator)
  navigator.serviceWorker.register("./sw.js").catch(() => {
    status.textContent = "离线资源未就绪，请联网重试";
  });
