// Binary Safari archives are decoded off the UI thread. No archived resource is loaded.
importScripts("./plist.js");
const noTable =
  "归档里没有找到个人课表。请在学校打开个人课表，等整张表显示后重新保存。";
function decode(main) {
  const bytes = main.WebResourceData;
  if (!(bytes instanceof Uint8Array) || bytes.length > 2000000) return "";
  // WebKit may serialize as UTF-8 even if the page declares an older encoding.
  for (const name of ["utf-8", main.WebResourceTextEncodingName, "gb18030"]) {
    if (!name || !/^(utf-?8|gb2312|gbk|gb18030|utf-16(le|be)?)$/i.test(name))
      continue;
    try {
      const html = new TextDecoder(name, { fatal: true }).decode(bytes);
      if (/星期|周[一二三四五六日天]/.test(html)) return html;
    } catch {}
  }
  return "";
}
self.onmessage = async ({ data: file }) => {
  try {
    const root = ApplePlist.parseBinary(
      new Uint8Array(await file.arrayBuffer()),
    );
    if (!root?.WebMainResource) throw Error();
    const queue = [root],
      seen = new Set();
    while (queue.length && seen.size < 64) {
      const frame = queue.shift();
      if (!frame || seen.has(frame)) continue;
      seen.add(frame);
      const main = frame.WebMainResource;
      if (Array.isArray(frame.WebSubframeArchives))
        queue.push(...frame.WebSubframeArchives.slice(0, 64 - queue.length));
      if (
        !main ||
        !/^https?:\/\/10\.134\.240\.(60|68|248)(?::80)?\/(xskbcx|xs_main)\.aspx(?:[?#]|$)/i.test(
          main.WebResourceURL,
        )
      )
        continue;
      const html = decode(main);
      if (html && /<table\b[^>]*\bid\s*=\s*["']?Table1\b/i.test(html))
        return postMessage({ html });
    }
    postMessage({ error: noTable });
  } catch {
    postMessage({
      error:
        "无法读取这个文件。请在 Safari 分享选项中选「网页归档」，不要选 PDF、截图或网址。",
    });
  }
};
