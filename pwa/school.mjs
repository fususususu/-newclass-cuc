import { takeSchedule } from "./bookmark.mjs";
// Keep archived markup inert. Only timetable text goes into the existing parser.
function tableText(html) {
  const template = document.createElement("template");
  template.innerHTML = html;
  const doc = template.content;
  if (doc.querySelector('input[type="password"]')) return "";
  for (const item of doc.querySelectorAll(
    "script,style,iframe,input,textarea,select,button,[hidden]",
  ))
    item.remove();
  const grid = doc.querySelector("table#Table1,table#table1");
  if (!grid || !/星期|周[一二三四五六日天]/.test(grid.textContent)) return "";
  const term = doc.textContent.match(
    /\d{4}\s*[-—]\s*\d{4}\s*学年\s*第\s*[一二12]\s*学期/,
  );
  const tables = [
    grid,
    ...Array.from(doc.querySelectorAll("table")).filter(
      (t) =>
        !t.contains(grid) &&
        /原上课/.test(t.textContent) &&
        /现上课/.test(t.textContent),
    ),
  ];
  for (const t of tables)
    for (const br of t.querySelectorAll("br")) br.replaceWith("\n");
  const text = [
    term?.[0] || "",
    ...tables.map((t) =>
      Array.from(t.rows, (r) =>
        Array.from(r.cells, (c) =>
          c.textContent.trim().replace(/\n\s*/g, "\n"),
        ).join("\t"),
      ).join("\n"),
    ),
  ].join("\n");
  return text.length <= 100000 && !/密码|验证码|__VIEWSTATE/.test(text)
    ? text
    : "";
}
const el = (id) => document.getElementById(id);
export function setupImport(save) {
  const modal = el("school"),
    input = el("pasteTable"),
    date = el("weekOne"),
    msg = el("notice"),
    result = el("result"),
    preview = el("preview");
  let job, deadline, rows, previewDate;
  // Older signed shortcuts send just the table. A chosen term travels with
  // the copied table, but never overrides a heading supplied by the school.
  const term = el("importTerm");
  const source = () => term?.value ? term.value + "\n" + input.value : input.value;
  if (term) {
    const now = new Date();
    const year = now.getFullYear() - (now.getMonth() < 7 ? 1 : 0);
    for (const y of [year - 1, year, year + 1]) {
      for (const n of [1, 2]) {
        const label = y + "-" + (y + 1) + "学年第" + n + "学期";
        term.add(new Option(label, label));
      }
    }
    term.onchange = () => {
      date.value = "";
      start();
    };
  }
  const archiveStatus = el("archiveStatus"),
    fileInput = el("archiveFile");
  // The shared import module may be newer than an already-open page.
  const apple = /iPhone|iPad|iPod/.test(navigator.userAgent) ||
    (navigator.platform === "MacIntel" && navigator.maxTouchPoints > 1);
  const transfer = el("campusTransfer");
  const quick = el("copyCampus");
  const transferText = el("transferText");
  const standalone = navigator.standalone || matchMedia("(display-mode: standalone)").matches;
  if (transfer && apple) {
    for (const id of ["campusStart", "campusLogin", "campusImport", "campusUpdate", "pasteCampus"])
      el(id).hidden = false;
    for (const id of ["shareStart", "shareUpdate", "shareLogin"]) {
      if (el(id)) el(id).hidden = false;
    }
    for (const id of ["pasteHome", "pasteUpdate"]) {
      const button = el(id);
      if (!button) continue;
      button.hidden = false;
      button.onclick = () => {
        button.closest("dialog")?.close();
        show();
        el("pasteCampus").click();
      };
    }
    el("pasteCampus").onclick = () => {
      manual.open = true;
      el("pasteNow").click();
    };
    el("copyCampus").onclick = async () => {
      if (!rows || !input.value) return;
      const text = "协和课表 · 第一周 " + date.value + "\n" + source();
      if (text.length > 100000) {
        el("transferStatus").textContent = "课表过长，无法复制。请改用网页归档。";
        return;
      }
      try {
        await navigator.clipboard.writeText(text);
        el("transferStatus").textContent = "已复制。打开主屏幕版粘贴并核对第一周日期。";
      } catch {
        const field = transferText || input;
        if (transferText) {
          field.value = text;
          field.hidden = false;
        } else manual.open = true;
        field.focus();
        field.select();
        el("transferStatus").textContent = "请长按选中内容，点「复制」。";
      }
    };
  }
  function reset() {
    if (transfer) {
      transfer.open = false;
      transfer.hidden = true;
      if (quick) quick.hidden = true;
      if (transferText) {
        transferText.value = "";
        transferText.hidden = true;
      }
      el("transferStatus").textContent = "";
    }
    archiveStatus.textContent = "";
    clearTimeout(deadline);
    job?.terminate();
    job = null;
    rows = null;
    msg.textContent = "";
    preview.replaceChildren();
    result.hidden = true;
    el("analyze").disabled = false;
  }
  el("pickArchive").onclick = () => fileInput.click();
  fileInput.onchange = () => {
    const file = fileInput.files[0];
    fileInput.value = "";
    if (!file) return;
    input.oninput();
    input.value = "";
    manual.open = false;
    setup.open = false;
    if (file.size > 8 * 1024 * 1024 || !file.size) {
      archiveStatus.textContent = "请选择不超过 8 MB 的非空网页归档。";
      return;
    }
    if (!/\.webarchive$/i.test(file.name)) {
      archiveStatus.textContent =
        "请选择 .webarchive 文件。请在 Safari 分享的「选项」里选择「网页归档」。";
      return;
    }
    archiveStatus.textContent = "正在本机读取归档…";
    const fail = (reason) => {
      reset();
      archiveStatus.textContent = reason;
    };
    try {
      const worker = (job = new Worker("./archive-worker.js"));
      deadline = setTimeout(
        () => fail("读取超时，请重新保存个人课表网页归档。"),
        10000,
      );
      worker.onerror = () => {
        if (job === worker) fail("归档读取失败，请联网刷新后重试。");
      };
      worker.onmessage = ({ data }) => {
        if (job !== worker || !modal.open) return;
        if (data.error) return fail(data.error);
        try {
          const text = tableText(data.html);
          if (!text) return fail("未识别到课表。请打开个人课表后重新保存。");
          input.value = text;
          intro.hidden = true;
          start();
        } catch {
          fail("课表格式不受支持，请确认归档来自个人课表页。");
        }
      };
      worker.postMessage(file);
    } catch {
      fail("无法启动本机归档读取，请联网刷新后重试。");
    }
  };
  function start() {
    reset();
    if (!input.value.trim()) {
      msg.textContent = "请先粘贴个人课表。";
      input.focus();
      return;
    }
    msg.textContent = "正在加载课表识别工具…";
    el("analyze").disabled = true;
    const fail = () => {
      reset();
      intro.hidden = false;
      msg.textContent = "加载或识别未完成，请检查网络后重试。当前课表未更改。";
    };
    try {
      job = new Worker("./reader.js");
    } catch {
      fail();
      return;
    }
    deadline = setTimeout(fail, 45000);
    job.onerror = fail;
    job.onmessage = ({ data, target }) => {
      if (job !== target) return;
      if (data.ready) {
        clearTimeout(deadline);
        deadline = setTimeout(fail, 7000);
        msg.textContent = "正在本机识别…";
        return;
      }
      reset();
      if (data.error) {
        intro.hidden = false;
        setup.open = false;
        msg.textContent = data.error;
        return;
      }
      if (intro.hidden) setup.open = false;
      rows = data.rows;
      previewDate = date.value = data.start;
      if (term) el("chooseTerm").hidden = !!data.semester && !term.value;
      const names = [...new Set(rows.map((r) => r.name))];
      const first = rows[0].date,
        last = rows.at(-1).date;
      el("summary").textContent =
        names.length + " 门课 · " + rows.length + " 次课";
      el("range").textContent = first + " 至 " + last;
      for (const name of names) {
        const list = rows.filter((r) => r.name === name),
          first = list[0];
        const li = document.createElement("li"),
          title = document.createElement("strong"),
          detail = document.createElement("div");
        title.textContent = name + " · " + list.length + " 次";
        detail.textContent =
          "首次 " + first.date + "  " + first.time + "  " + first.room;
        li.append(title, detail);
        preview.append(li);
      }
      msg.textContent =
        (data.semester
          ? (term?.value ? "已选学期" : data.semester) + "，请核对第一周周一和课程。"
          : "课表未注明学期，请选择教务学期或手动核对第一周周一。") +
        (data.review ? " 含调停补课信息，请与学校原表核对。" : "");
      result.hidden = false;
      if (transfer) {
        transfer.hidden = !apple || !intro.hidden || standalone;
        if (quick) quick.hidden = transfer.hidden;
      }
      el("weekLabel").hidden = false;
      if (intro.hidden) modal.scrollTop = 0;
      else modal.scrollTop = modal.scrollHeight;
    };
    job.postMessage({ text: source(), start: date.value, reportReady: true });
  }
  const setup = el("setupBookmark"),
    intro = el("takeIntro"),
    manual = el("manualTable");
  const code =
    "javascript:" +
    encodeURIComponent(
      "void (" + takeSchedule.toString().replace(/\n */g, " ") + ")()",
    );
  el("copyBookmark").onclick = async () => {
    const hint = el("copyStatus");
    try {
      await navigator.clipboard.writeText(code);
      hint.textContent = "已复制。编辑书签，把网址替换为刚复制的代码。";
    } catch {
      const field = el("bookmarkCode");
      field.value = code;
      field.hidden = false;
      field.focus();
      field.select();
      hint.textContent = "请长按下方代码，全选并复制。";
    }
  };
  const show = () => {
    modal.showModal();
    modal.scrollTop = 0;
  };
  el("solo").onclick = show;
  el("directSchool").hidden = false;
  el("directSchool").onclick = show;
  function openEntry() {
    if (["#school", "#archive"].includes(location.hash) && !modal.open) show();
    if (!location.hash.startsWith("#take=")) return;
    const payload = location.hash.slice(6);
    history.replaceState(null, "", location.pathname + location.search);
    if (!modal.open) show();
    input.oninput();
    intro.hidden = false;
    input.value = "";
    try {
      if (!payload || payload.length > 1200000) throw Error();
      const text = decodeURIComponent(payload);
      if (
        text.length > 100000 ||
        /密码|验证码|__VIEWSTATE/.test(text) ||
        !/星期|周[一二三四五六日天]/.test(text)
      )
        throw Error();
      input.value = text;
      intro.hidden = true;
      manual.open = false;
      start();
    } catch {
      msg.textContent = "取课数据无效，请从学校课表页重新取课。";
    }
  }
  window.addEventListener("hashchange", openEntry);
  el("schoolOption").onclick = () => {
    el("auth").close();
    show();
  };
  el("exitSchool").onclick = () => modal.close();
  modal.onclose = () => {
    if (modal.open) return;
    if (["#school", "#archive"].includes(location.hash))
      history.replaceState(null, "", location.pathname + location.search);
    reset();
    intro.hidden = false;
    manual.open = false;
    el("copyStatus").textContent = "";
    input.value = "";
    if (term) term.value = "";
    date.value = "";
    el("weekLabel").hidden = true;
  };
  input.oninput = () => {
    reset();
    if (term) term.value = "";
    date.value = "";
    el("weekLabel").hidden = true;
  };
  date.onchange = () => {
    if (!rows || date.value !== previewDate) start();
  };
  el("pasteNow").onclick = async () => {
    try {
      const text = await navigator.clipboard.readText();
      if (!modal.open) return;
      if (
        !text ||
        text.length > 100000 ||
        !/星期|周[一二三四五六日天]|课程表/.test(text)
      )
        throw Error();
      const stamp = /^协和课表 · 第一周 (\d{4}-\d\d-\d\d)\r?\n/.exec(text);
      input.value = stamp ? text.slice(stamp[0].length) : text;
      input.oninput();
      if (stamp) date.value = stamp[1];
      manual.open = false;
      intro.hidden = true;
      start();
    } catch {
      msg.textContent = "请复制学校个人课表，长按下方输入框粘贴后点预览。";
      input.focus();
    }
  };
  el("analyze").onclick = start;
  openEntry();
  el("useTable").onclick = () => {
    if (!rows) return;
    try {
      if (save(rows)) modal.close();
    } catch {
      msg.textContent = "保存失败，请检查浏览器本地存储空间。";
    }
  };
}
