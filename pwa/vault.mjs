import { api } from "./config.mjs";
const bytes = (s) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
const encode = (b) =>
  btoa(Array.from(b, (n) => String.fromCharCode(n)).join(""));
export const secret = () => encode(crypto.getRandomValues(new Uint8Array(32)));
export function parse(code) {
  const parts = code.split(".");
  if (
    parts.length < 2 ||
    parts.length > 3 ||
    !parts.every(
      (p) => /^[A-Za-z0-9+/]{43}=$/.test(p) && bytes(p).length === 32,
    )
  )
    throw Error("配对码无效");
  return parts;
}
async function key(s) {
  return crypto.subtle.importKey("raw", bytes(s), "AES-GCM", false, [
    "encrypt",
    "decrypt",
  ]);
}
export async function seal(data, s) {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const cipher = await crypto.subtle.encrypt(
    { name: "AES-GCM", iv },
    await key(s),
    new TextEncoder().encode(JSON.stringify(data)),
  );
  return encode(iv) + "." + encode(new Uint8Array(cipher));
}
export async function open(box, s) {
  const [iv, cipher] = box.split(".");
  const plain = await crypto.subtle.decrypt(
    { name: "AES-GCM", iv: bytes(iv) },
    await key(s),
    bytes(cipher),
  );
  return JSON.parse(new TextDecoder().decode(plain));
}
function requestId() {
  if (typeof crypto.randomUUID === "function") return crypto.randomUUID();
  const buf = crypto.getRandomValues(new Uint8Array(16));
  buf[6] = (buf[6] & 0x0f) | 0x40;
  buf[8] = (buf[8] & 0x3f) | 0x80;
  const hex = Array.from(buf, (n) => n.toString(16).padStart(2, "0")).join("");
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}
export async function request(path, token, body, etag) {
  let id = requestId();
  const controller = new AbortController(),
    timer = setTimeout(() => controller.abort(), 9000);
  try {
    const r = await fetch(api + path, {
      method: body ? "POST" : "GET",
      redirect: "error",
      cache: "no-store",
      credentials: "omit",
      signal: controller.signal,
      headers: {
        Authorization: "Bearer " + token,
        "X-Request-Id": id,
        ...(etag ? { "If-None-Match": etag } : {}),
      },
      body,
    });
    id = r.headers.get("X-Request-Id") || id;
    if (r.status === 304) return null;
    if (r.status === 204) return { box: "", etag: null };
    if (!r.ok) throw Error(String(r.status));
    return { box: await r.text(), etag: r.headers.get("etag") };
  } catch (e) {
    console.warn("课表请求", id, e.name, e.message);
    throw e;
  } finally {
    clearTimeout(timer);
  }
}
