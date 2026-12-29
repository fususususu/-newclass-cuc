import { localCampus } from "./config.mjs";
import { open, request, parse } from "./vault.mjs";
const el = (id) => document.getElementById(id);
const dialog = el("winDialog"),
  msg = el("winMsg");
const clock = () => Math.floor(Date.now() / 1000);
let interval,
  version = 0;
export function attach(pc, update) {
  if (!localCampus || !pc?.session) return;
  const current = ++version;
  clearInterval(interval);
  const status = el("pcStatus");
  let working = false,
    countdown;
  function display(data) {
    status.textContent =
      data.status + (data.when ? " · 上次上传 " + data.when : "");
    el("pcSetup").hidden = data.enabled;
    el("pcRunning").hidden = !data.enabled;
    el("invite").hidden = data.bound;
    el("checkNow").disabled = data.expired;
    el("issue").disabled = !data.ready;
  }
  async function act(path, body = {}) {
    if (working || current !== version) return;
    working = true;
    const controller = new AbortController(),
      timeout = setTimeout(() => controller.abort(), 55000);
    try {
      const r = await fetch("/" + path, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ ...body, session: pc.session }),
        cache: "no-store",
        redirect: "error",
        signal: controller.signal,
      });
      const data = await r.json();
      if (current !== version) return;
      if (!r.ok) throw Error(data.error);
      if (data.rows) update(data.rows);
      if (data.status) display(data);
      return data;
    } catch (e) {
      (dialog.open ? msg : status).textContent =
        e.message || "同步失败，请检查网络";
    } finally {
      working = false;
      clearTimeout(timeout);
    }
  }
  el("pc").hidden = false;
  display(pc);
  el("enable").onclick = async () => {
    status.textContent = "正在加密备份…";
    await act("enable", { invite: el("invite").value });
    el("invite").value = "";
  };
  el("pause").onclick = () => act("pause");
  el("checkNow").onclick = () => {
    status.textContent = "正在读取教务课表…";
    act("sync", { manual: true });
  };
  interval = setInterval(() => {
    if (!el("pcRunning").hidden && !document.querySelector("dialog[open]"))
      act("sync");
  }, 60000);
  el("issue").onclick = async () => {
    const data = await act("qr");
    if (!data) return;
    const qr = window.qrcode(0, "M");
    qr.addData(data.url);
    qr.make();
    el("winQr").src = qr.createDataURL(5, 20);
    el("winDesktop").hidden = false;
    el("pin").value = "";
    el("approve").disabled = false;
    dialog.showModal();
    function tick() {
      const left = data.deadline - clock();
      msg.textContent =
        left > 0 ? "剩余 " + left + " 秒" : "已过期，请重新生成";
      if (left <= 0) {
        clearInterval(countdown);
        el("approve").disabled = true;
        el("winQr").removeAttribute("src");
      }
    }
    tick();
    countdown = setInterval(tick, 1000);
  };
  el("approve").onclick = async () => {
    const code = el("pin").value.trim();
    if (!/^\d{6}$/.test(code)) {
      el("pin").focus();
      return;
    }
    clearInterval(countdown);
    el("approve").disabled = true;
    const data = await act("confirm", { code });
    if (data?.approved) {
      dialog.close();
      status.textContent =
        "已发送授权，请在手机查看课表。若数字有误，请重新扫码。";
    }
  };
  el("winClose").onclick = () => dialog.close();
  dialog.onclose = () => {
    clearInterval(countdown);
    el("winQr").removeAttribute("src");
    el("pin").value = "";
    msg.textContent = "";
    act("cancel");
  };
}
export async function receive(pull) {
  if (!location.hash.startsWith("#windows=")) return;
  const hash = location.hash.slice(9);
  history.replaceState(null, "", location.pathname + location.search);
  dialog.showModal();
  el("winTitle").textContent = "Windows 授权";
  el("winClose").onclick = () => dialog.close();
  let timer;
  dialog.onclose = () => {
    clearTimeout(timer);
    el("digits").textContent = "";
    msg.textContent = "";
    el("winMobile").hidden = true;
  };
  try {
    const [until, encoded] = hash.split(".");
    const k = decodeURIComponent(encoded);
    if (
      !/^\d{10}$/.test(until) ||
      !/^[-\w+/]{43}=$/.test(k) ||
      +until > clock() + 155
    )
      throw Error();
    if (clock() >= +until) {
      msg.textContent = "二维码已过期，请在电脑上重新生成。";
      return;
    }
    const pin = String(
      crypto.getRandomValues(new Uint32Array(1))[0] % 1000000,
    ).padStart(6, "0");
    const token = btoa(
      String.fromCharCode(
        ...new Uint8Array(
          await crypto.subtle.digest(
            "SHA-256",
            new TextEncoder().encode("win:" + k + ":" + pin),
          ),
        ),
      ),
    );
    el("digits").textContent = pin;
    el("winMobile").hidden = false;
    let fails = 0;
    async function poll() {
      if (!dialog.open) return;
      if (clock() >= +until) {
        msg.textContent = "登录超时，请重新扫码。";
        el("winMobile").hidden = true;
        return;
      }
      msg.textContent =
        (fails ? "网络波动，正在重试 · " : "等待电脑确认 · ") +
        (+until - clock()) +
        " 秒";
      try {
        const result = await request("/pair", token);
        fails = 0;
        if (!dialog.open) return;
        if (!result?.box) {
          timer = setTimeout(poll, 3000);
          return;
        }
        const code = await open(result.box, k);
        if (parse(code).length !== 2) throw Error();
        if (!dialog.open) return;
        dialog.close();
        await pull(code);
      } catch (e) {
        if (!dialog.open) return;
        const reason = e?.message || e?.name || "未知错误";
        if (
          ++fails <= 3 &&
          clock() < +until &&
          !/^\d{3}$/.test(reason) &&
          reason !== "配对码无效"
        ) {
          msg.textContent =
            "网络波动（" + reason + "），正在重试 · " + (+until - clock()) + " 秒";
          timer = setTimeout(poll, 3000);
          return;
        }
        msg.textContent =
          "连接失败（" + reason + "），请检查网络并重新扫码。";
      }
    }
    poll();
  } catch {
    msg.textContent = "无效的二维码，请重新扫码。";
  }
}
