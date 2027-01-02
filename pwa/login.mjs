import { api, localCampus } from "./config.mjs";
import { secret, open, parse, request } from "./vault.mjs";
const el = (id) => document.getElementById(id);
const dialog = el("auth"),
  feedback = el("authStatus");
let session = 0,
  timer,
  challenge;
async function campus(path, body) {
  const timeout = new AbortController(),
    t = setTimeout(() => timeout.abort(), 55000);
  try {
    const res = await fetch(path, {
      method: "POST",
      redirect: "error",
      cache: "no-store",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(body),
      signal: timeout.signal,
    });
    const data = await res.json();
    if (!res.ok) throw Error(data.error || "请求失败");
    return data;
  } finally {
    clearTimeout(t);
  }
}
async function refresh() {
  const id = ++session;
  challenge = null;
  el("answer").value = "";
  el("captcha").removeAttribute("src");
  el("submit").disabled = el("refreshCode").disabled = true;
  feedback.textContent = "正在连接校内教务系统…";
  try {
    const data = await campus("/captcha", {});
    if (id !== session) return;
    el("captcha").src = "data:image/gif;base64," + data.image;
    challenge = data.id;
    feedback.textContent = "";
    el("submit").disabled = false;
  } catch {
    if (id === session)
      feedback.textContent = "无法获取验证码，请连接校园网后刷新。";
  } finally {
    if (id === session) el("refreshCode").disabled = false;
  }
}
export function setupLogin(importLocal, connect) {
  if (!localCampus && !api) return;
  el("signIn").hidden = false;
  el("campusForm").hidden = !localCampus;
  el("methods").hidden = localCampus;
  el("linkForm").hidden = true;
  el("pairOption").onclick = () => {
    dialog.close();
    el("manage").click();
    el("code").focus();
  };
  el("signIn").onclick = async () => {
    dialog.showModal();
    if (localCampus) {
      refresh();
      return;
    }
    el("methods").hidden = false;
    el("linkForm").hidden = true;
  };
  el("androidOption").onclick = async () => {
    el("methods").hidden = true;
    el("linkForm").hidden = false;
    const id = ++session,
      k = secret(),
      expiry = Math.floor(Date.now() / 1000) + 120;
    const token = btoa(
      String.fromCharCode(
        ...new Uint8Array(
          await crypto.subtle.digest("SHA-256", new TextEncoder().encode(k)),
        ),
      ),
    );
    const code = "cuc-login." + expiry + "." + k;
    const qr = window.qrcode(0, "M");
    qr.addData(code);
    qr.make();
    el("qr").src = qr.createDataURL(5, 18);
    el("match").textContent = token.slice(0, 6);
    el("copyChallenge").onclick = async () => {
      try {
        await navigator.clipboard.writeText(code);
        el("copyChallenge").textContent = "已复制登录码";
      } catch {
        feedback.textContent = "请使用安卓扫码";
      }
    };
    const poll = async () => {
      if (session !== id) return;
      const left = expiry - Math.floor(Date.now() / 1000);
      if (left <= 0) {
        feedback.textContent = "登录码已过期，请关闭并重新登录。";
        el("qr").removeAttribute("src");
        return;
      }
      feedback.textContent = "等待安卓确认 · " + left + " 秒";
      try {
        const result = await request("/pair", token);
        if (session !== id) return;
        if (result?.box) {
          const read = await open(result.box, k);
          if (parse(read).length !== 2) throw Error();
          dialog.close();
          await connect(read);
          return;
        }
        timer = setTimeout(poll, 3500);
      } catch {
        if (id === session)
          feedback.textContent = "连接失败，请检查网络后重新登录。";
      }
    };
    timer = setTimeout(poll, 2500);
  };
  el("dismiss").onclick = () => dialog.close();
  dialog.onclose = () => {
    session++;
    clearTimeout(timer);
    el("campusForm").reset();
    challenge = null;
    el("qr").removeAttribute("src");
    feedback.textContent = "";
    el("copyChallenge").onclick = null;
    el("copyChallenge").textContent = "复制登录码";
  };
  el("refreshCode").onclick = refresh;
  el("campusForm").onsubmit = async (e) => {
    e.preventDefault();
    if (!localCampus || !challenge) return;
    const id = session,
      body = {
        id: challenge,
        account: el("student").value,
        password: el("pwd").value,
        code: el("answer").value,
      };
    challenge = null;
    el("pwd").value = "";
    el("submit").disabled = el("refreshCode").disabled = true;
    feedback.textContent = "正在登录并获取本学期课表…";
    try {
      const data = await campus("/login", body);
      if (id === session) {
        await importLocal(data.rows, data, body);
        if (id === session) dialog.close();
      }
    } catch (err) {
      if (id === session)
        feedback.textContent = err.message + "。请刷新验证码后再试。";
    } finally {
      body.password = "";
      if (id === session) el("refreshCode").disabled = false;
    }
  };
}
