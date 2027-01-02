// Runs only in the user's school tab after they select their saved bookmark.
// No remote script, form submission, credentials or cookie access.
export async function takeSchedule() {
  const base = "https://fususususu.github.io/-newclass-cuc/";
  if (!/^http:\/\/10\.134\.240\.(60|68|248)$/.test(location.origin))
    return alert("请在协和教务系统登录后使用此书签。");
  const locked = (d) => d.querySelector('input[type="password"]');
  const grid = (d) =>
    Array.from(d.querySelectorAll("table#Table1,table#table1")).find(
      (t) =>
        /星期|周[一二三四五六日天]/.test(t.textContent) &&
        /第.{1,5}节/.test(t.textContent),
    );
  const expired = "请先登录学校教务，进入学生首页后再点书签。";
  if (locked(document)) return alert(expired);
  try {
    let doc = document;
    if (!grid(doc)) {
      for (const frame of document.querySelectorAll("iframe,frame")) {
        const inner = frame.contentDocument;
        if (
          inner &&
          grid(inner) &&
          /\/xskbcx\.aspx$/i.test(inner.location.pathname)
        ) {
          doc = inner;
          break;
        }
      }
    }
    if (!grid(doc)) {
      if (!/\/xs_main\.aspx$/i.test(location.pathname)) return alert(expired);
      const link = Array.from(document.links).find(
        (a) =>
          a.origin === location.origin && /^\/xskbcx\.aspx$/i.test(a.pathname),
      );
      if (!link) return alert("请打开「信息查询 → 个人课表」，再点一次书签。");
      const controller = new AbortController();
      const timer = setTimeout(() => controller.abort(), 20000);
      try {
        const res = await fetch(link.href, {
          credentials: "same-origin",
          redirect: "error",
          cache: "no-store",
          signal: controller.signal,
        });
        if (!res.ok)
          return alert(
            "教务请求失败 HTTP " + res.status + "，请在个人课表页使用书签。",
          );
        const bytes = await res.arrayBuffer();
        const utf =
          /utf-?8/i.test(res.headers.get("content-type") || "") ||
          /charset=["']?utf-?8/i.test(
            new TextDecoder().decode(bytes.slice(0, 1024)),
          );
        const html = new TextDecoder(utf ? "utf-8" : "gb18030").decode(bytes);
        doc = new DOMParser().parseFromString(html, "text/html");
      } finally {
        clearTimeout(timer);
      }
    }
    if (locked(doc)) return alert(expired);
    const table = grid(doc);
    if (!table) return alert("未找到个人课表。请打开本学期个人课表后重试。");
    const selected = pattern => {
      const fields = Array.from(doc.querySelectorAll("select")).filter(s =>
        pattern.test((s.name || s.id).split("$").pop()));
      const option = fields.length === 1 && fields[0].selectedOptions[0];
      return option ? [option.text.trim(), option.value.trim()] : [];
    };
    const year = selected(/^(?:ddl|drop)?(?:xn|xnd|year)$/i)
      .map(x => x.match(/^((?:19|20)\d{2})\s*[-—–－/]\s*((?:19|20)\d{2})$/)).find(Boolean);
    const part = selected(/^(?:ddl|drop)?(?:xq|xqd|term|semester)$/i)
      .map(x => x.match(/^(?:第)?\s*([一二12])\s*(?:学期)?$/)).find(Boolean);
    const title = doc.body.textContent.match(/((?:19|20)\d{2})\s*[-—–－/]\s*((?:19|20)\d{2})\s*学年(?:度)?\s*第?\s*([一二12])\s*学期/);
    const label = (y, t) => Number(y[2]) === Number(y[1]) + 1 ?
      y[1] + "-" + y[2] + "学年第" + ("一1".includes(t) ? "1" : "2") + "学期" : "";
    const chosen = year && part ? label(year, part[1]) : "";
    const heading = title ? label(title, title[3]) : "";
    if (chosen && heading && chosen !== heading)
      return alert("课表标题和所选学期不一致，请刷新后重试。");
    const tables = [
      table,
      ...Array.from(doc.querySelectorAll("table")).filter(
        (t) =>
          !t.contains(table) &&
          /原上课/.test(t.textContent) &&
          /现上课/.test(t.textContent),
      ),
    ];
    function cell(td) {
      const c = td.cloneNode(true);
      for (const x of c.querySelectorAll(
        "script,style,input,select,textarea,button,iframe,[hidden]",
      ))
        x.remove();
      for (const br of c.querySelectorAll("br")) br.replaceWith("\n");
      return c.textContent.trim().replace(/\n\s*/g, "\n");
    }
    const text = [
      chosen || heading,
      ...tables.map((t) =>
        Array.from(t.rows, (r) => Array.from(r.cells, cell).join("\t")).join(
          "\n",
        ),
      ),
    ].join("\n");
    if (text.length > 100000 || /密码|验证码|__VIEWSTATE/.test(text))
      return alert("课表格式异常，已停止导入。");
    const link = document.createElement("a");
    link.rel = "noreferrer noopener";
    link.target = "_self";
    link.href = base + "#take=" + encodeURIComponent(text);
    link.click();
  } catch {
    alert("读取未完成。请检查校园网，打开个人课表后再点书签。");
  }
}
