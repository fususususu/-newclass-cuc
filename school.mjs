const el = (id) => document.getElementById(id);
export function setupImport(save) {
  const modal = el("school"),
    input = el("pasteTable"),
    date = el("weekOne"),
    msg = el("notice"),
    result = el("result"),
    preview = el("preview");
  let job, deadline, rows;
  function reset() {
    clearTimeout(deadline);
    job?.terminate();
    job = null;
    rows = null;
    msg.textContent = "";
    preview.replaceChildren();
    result.hidden = true;
    el("analyze").disabled = false;
  }
  function start() {
    reset();
    if (!input.value.trim()) {
      msg.textContent = "请先粘贴个人课表。";
      input.focus();
      return;
    }
    msg.textContent = "正在本机识别…";
    el("analyze").disabled = true;
    const fail = () => {
      reset();
      msg.textContent = "识别未完成，请重新打开页面并粘贴完整课表。";
    };
    try {
      job = new Worker("./reader.js");
    } catch {
      fail();
      return;
    }
    deadline = setTimeout(fail, 7000);
    job.onerror = fail;
    job.onmessage = ({ data }) => {
      reset();
      if (data.error) {
        msg.textContent = data.error;
        return;
      }
      rows = data.rows;
      date.value = data.start;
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
          ? "请核对第一周周一和课程。"
          : "未识别到学期，请核对第一周周一。") +
        (data.review ? " 含调停补课信息，请与学校原表核对。" : "");
      result.hidden = false;
      el("weekLabel").hidden = false;
      modal.scrollTop = modal.scrollHeight;
    };
    job.postMessage({ text: input.value, start: date.value });
  }
  const show = () => {
    modal.showModal();
    modal.scrollTop = 0;
  };
  el("solo").onclick = show;
  el("directSchool").hidden = false;
  el("directSchool").onclick = show;
  function openEntry() {
    if (location.hash === "#school" && !modal.open) show();
  }
  window.addEventListener("hashchange", openEntry);
  openEntry();
  el("schoolOption").onclick = () => {
    el("auth").close();
    show();
  };
  el("exitSchool").onclick = () => modal.close();
  modal.onclose = () => {
    if (location.hash === "#school")
      history.replaceState(null, "", location.pathname + location.search);
    reset();
    input.value = "";
    date.value = "";
    el("weekLabel").hidden = true;
  };
  input.oninput = () => {
    reset();
    date.value = "";
    el("weekLabel").hidden = true;
  };
  date.onchange = start;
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
      input.value = text;
      input.oninput();
      start();
    } catch {
      msg.textContent = "请复制学校个人课表，长按下方输入框粘贴后点预览。";
      input.focus();
    }
  };
  el("analyze").onclick = start;
  el("useTable").onclick = () => {
    if (!rows) return;
    try {
      if (save(rows)) modal.close();
    } catch {
      msg.textContent = "保存失败，请检查浏览器本地存储空间。";
    }
  };
}
