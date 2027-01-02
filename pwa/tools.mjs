import ICAL from "./ical.mjs";
import { places, dining } from "./places.mjs";

const $ = (id) => document.getElementById(id);
const day = 86400000;
const date = (t) => new Date(t).toISOString().slice(0, 10);
const order = (a, b) => (a.date + a.time).localeCompare(b.date + b.time);
function el(tag, text, cls) {
  const item = document.createElement(tag);
  if (text != null) item.textContent = text;
  if (cls) item.className = cls;
  return item;
}
function button(text, action, cls) {
  const b = el("button", text, cls);
  b.type = "button";
  b.onclick = action;
  return b;
}
function group(...children) {
  const row = el("div", null, "actions");
  row.append(...children);
  return row;
}
function exportCalendar(rows) {
  const cal = new ICAL.Component("vcalendar");
  cal.updatePropertyWithValue("version", "2.0");
  cal.updatePropertyWithValue("prodid", "-//Xiehe//Schedule//ZH");
  for (const [i, r] of rows.entries()) {
    const event = new ICAL.Event();
    const times = r.time.match(/\d{1,2}:\d{2}/g);
    const time = (t) =>
      ICAL.Time.fromString(r.date + "T" + t.padStart(5, "0") + ":00");
    event.uid = r.date + "-" + i + "@xiehe.local";
    event.component.updatePropertyWithValue(
      "dtstamp",
      ICAL.Time.fromJSDate(new Date(), true),
    );
    event.summary = r.name;
    event.location = r.room;
    event.description = r.period;
    if (times?.length === 2) {
      event.startDate = time(times[0]);
      event.endDate = time(times[1]);
    } else {
      event.startDate = ICAL.Time.fromDateString(r.date);
      event.endDate = ICAL.Time.fromDateString(date(Date.parse(r.date) + day));
    }
    cal.addSubcomponent(event.component);
  }
  const a = el("a");
  a.href = URL.createObjectURL(
    new Blob([cal.toString() + "\r\n"], {
      type: "text/calendar;charset=utf-8",
    }),
  );
  a.download = "协和课表.ics";
  document.body.append(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(a.href), 60000);
}

export function setupTools({ read, move, store, localCampus, connected=()=>false, onPlanner=()=>{} }) {
  const panel = $("panel"),
    modal = $("editor"),
    defaultStorage = "cucPlanner";
  let storage=defaultStorage;
  let page = "day",
    items = [],
    theme = "朱红",
    filter = "全部",
    offset = 0;
  try {
    const saved = JSON.parse(localStorage.getItem(storage));
    if (Array.isArray(saved?.items)) items = saved.items;
    if (saved?.theme) theme = saved.theme;
  } catch {}
  const paint = () => (document.body.dataset.theme = theme);
  paint();
  function persist(next, color = theme) {
    next=next.map(item=>item.uid?item:{...item,uid:crypto.randomUUID()});
    localStorage.setItem(
      storage,
      JSON.stringify({ items: next, theme: color }),
    );
    items = next;
    theme = color;
    onPlanner();
    paint();
    draw();
  }
  function show(next) {
    page = next;
    if (next === "week") {
      offset = 0;
      move(read().today);
    }
    draw();
    window.scrollTo(0, 0);
  }
  const home = () => show("day");
  const jump = (t) => {
    move(t);
    home();
  };
  for (const b of $("tabs").children) b.onclick = () => show(b.dataset.page);
  const canEdit = () => (!localCampus || connected()) && !read().state.code;
  function edit(kind, old, initial) {
    const course = kind === "课程";
    const { state, today, focus } = read();
    if (course && !canEdit()) return;
    const times = old?.time.match(/\d{1,2}:\d{2}/g) || [];
    $("entryTitle").textContent = (old ? "编辑" : "添加") + kind;
    $("entryName").value = old?.name || "";
    $("entryDate").value =
      old?.date || date(initial ?? (course ? focus : today));
    $("entryTime").value =
      times[0]?.padStart(5, "0") || (course ? "08:00" : "");
    $("entryEnd").value = course ? times[1]?.padStart(5, "0") || "09:40" : "";
    $("entryTime").required = $("entryEnd").required = course;
    $("endLabel").hidden = !course;
    $("entryRoom").value = old?.room || "";
    $("entryError").textContent = "";
    $("removeEntry").hidden = !old;
    $("cancelEntry").onclick = () => modal.close();
    function commit(remove) {
      try {
        const name = $("entryName").value.trim(),
          when = $("entryDate").value;
        const start = $("entryTime").value,
          end = $("entryEnd").value;
        if (!remove && !name) throw Error("请填写名称。");
        if (!remove && course && start >= end)
          throw Error("结束时间需晚于开始时间。");
        const row = {
          name,
          date: when,
          time: course ? start + "-" + end : start,
          room: $("entryRoom").value.trim(),
        };
        if (course) {
          if (read().state !== state || !canEdit())
            throw Error("课表已更新，请重新打开。");
          const rows = (state.rows || []).filter((r) => r !== old);
          if (!remove)
            rows.push({
              ...row,
              period:
                old && old.date === when && old.time === row.time
                  ? old.period
                  : "自定义",
            });
          if (!rows.length) throw Error("最后一节课请在「我的数据」中清除。");
          store(rows.sort(order), Date.parse(remove ? old.date : when));
          home();
        } else {
          const next = items.filter((r) => r !== old);
          if (!remove) next.push({ ...old, ...row, kind, done: old?.done || false });
          filter = "全部";
          persist(next);
        }
        modal.close();
      } catch (err) {
        $("entryError").textContent =
          err.message || "保存失败，请检查存储空间。";
      }
    }
    $("entry").onsubmit = (e) => {
      e.preventDefault();
      commit(false);
    };
    $("removeEntry").onclick = () => {
      if (confirm("删除这条" + kind + "？")) commit(true);
    };
    modal.showModal();
  }
  function editable(article, row) {
    if (canEdit())
      article.append(button("编辑", () => edit("课程", row), "small"));
  }
  function week(rows, focus) {
    const start =
      focus - ((new Date(focus).getUTCDay() + 6) % 7) * day + offset * 7 * day;
    const change = (n) => {
      offset += n;
      draw();
    };
    panel.append(
      el("h2", date(start) + " 至 " + date(start + 6 * day).slice(5)),
      group(
        button("上一周", () => change(-1)),
        button("回到本周", () => {
          offset = 0;
          move(read().today);
        }),
        button("下一周", () => change(1)),
      ),
    );
    for (let i = 0; i < 7; i++) {
      const t = start + i * day,
        key = date(t);
      const list = rows.filter((r) => r.date === key);
      const b = button("", () => jump(t), "weekRow");
      b.append(el("b", "周" + "一二三四五六日"[i] + "  " + key.slice(5)));
      for (const r of list)
        b.append(
          el("span", [r.time, r.name, r.room].filter(Boolean).join("　")),
        );
      for (const r of items.filter((r) => !r.done && r.date === key))
        b.append(el("strong", r.kind + " · " + r.name));
      if (b.children.length === 1) b.append(el("span", "暂无安排"));
      panel.append(b);
    }
  }
  function study(rows, today) {
    const types = ["作业", "考试", "倒计时"];
    panel.append(
      el("h2", "学习计划"),
      group(...types.map((k) => button("＋ " + k, () => edit(k), "tint"))),
      el("p", "点计划可编辑或删除，云同步可在「我的数据」开启。"),
      group(
        ...["全部", ...types].map((k) =>
          button(
            k,
            () => {
              filter = k;
              draw();
            },
            filter === k ? "active" : "",
          ),
        ),
      ),
    );
    const list = items
      .filter((r) => filter === "全部" || r.kind === filter)
      .sort((a, b) => Number(a.done) - Number(b.done) || order(a, b));
    if (!list.length) panel.append(el("p", "暂无计划，选择上方类型添加。"));
    for (const r of list) {
      const days = (Date.parse(r.date) - today) / day;
      const label = r.done
        ? "已完成"
        : days === 0
          ? "今天"
          : days > 0
            ? "还有 " + days + " 天"
            : "已过 " + -days + " 天";
      const b = button("", () => edit(r.kind, r), "plan");
      b.append(
        el("strong", r.kind + " · " + r.name),
        el("span", [label, r.date, r.time, r.room].filter(Boolean).join(" · ")),
      );
      const check = button(
        r.done ? "撤销" : "完成",
        () =>
          persist(items.map((x) => (x === r ? { ...x, done: !x.done } : x))),
        "small",
      );
      panel.append(group(b, check));
    }
    const counts = new Map();
    for (const r of rows) counts.set(r.name, (counts.get(r.name) || 0) + 1);
    panel.append(
      el("h2", "课程统计"),
      el(
        "p",
        counts.size +
          " 门 · 共 " +
          rows.length +
          " 次 · 今天起 " +
          rows.filter((r) => r.date >= date(today)).length +
          " 次",
      ),
    );
    for (const [name, n] of [...counts].sort((a, b) => b[1] - a[1])) {
      const meter = el("progress");
      meter.max = rows.length;
      meter.value = n;
      panel.append(group(el("b", name), meter, el("span", n + " 次")));
    }
  }
  let stopMap;
  function campus() {
    panel.append(el("h2", "校园服务"));
    const links = group();
    for (const [title, url] of [
      ["教务部", "https://cuc.fjnu.edu.cn/jw/main.psp"],
      ["校历", "https://cuc.fjnu.edu.cn/jw/2022/0411/c784a10345/page.htm"],
      ["学院通知", "https://cuc.fjnu.edu.cn/315/list.htm"],
      ["图书馆", "https://cuc.fjnu.edu.cn/tsg/"],
      ["学工系统", "https://cucxg.fjnu.edu.cn"],
    ]) {
      const a = el("a", title);
      a.href = url;
      a.target = "_blank";
      a.rel = "noopener noreferrer";
      links.append(a);
    }
    panel.append(links);
    const search = el("input"),
      matches = group(),
      view = el("div", null, "mapView"),
      sheet = el("div", null, "sheet");
    const pin = el("i"),
      img = el("img"),
      caption = el("p");
    const frame = el("div", null, "campusFrame"),
      status = el("div", "正在加载校园地图…", "mapStatus"),
      controls = group();
    frame.append(view, status);
    status.setAttribute("role", "status");
    view.tabIndex = 0;
    view.setAttribute("aria-label", "校园地图，可用方向键移动，加减键缩放");
    img.alt = "旗山主校区与河西校区示意图";
    img.draggable = false;
    sheet.append(img, pin);
    view.append(sheet);
    let zoom = 1, place = places[0], ready = false, full = false;
    const markers = el("div", null, "mapMarkers"),
      chooser = el("dialog", null, "mapChooser"),
      toggle = button("隐藏标记", () => {
        markers.hidden = !markers.hidden;
        toggle.textContent = markers.hidden ? "显示标记" : "隐藏标记";
        toggle.setAttribute("aria-pressed", String(!markers.hidden));
      });
    toggle.setAttribute("aria-pressed", "true");
    caption.setAttribute("aria-live", "polite");
    chooser.setAttribute("aria-label", "选择附近地点");
    sheet.append(markers);
    let lastZoom, lastPlace, moved = false, origin;
    function selectMarker(p) {
      if (chooser.open) chooser.close();
      locate(p);
      view.focus({preventScroll: true});
      caption.scrollIntoView({block: "nearest"});
    }
    function openMarker(group) {
      if (group.length === 1) return selectMarker(group[0]);
      chooser.replaceChildren(
        el("h2", "附近的 " + group.length + " 个地点"),
        button("关闭", () => chooser.close(), "mapClose"),
      );
      for (const p of group) {
        const item = button(p[0], () => selectMarker(p), "mapChoice");
        item.dataset.place = p[0];
        if (p === place) item.setAttribute("aria-current", "true");
        chooser.append(item);
      }
      chooser.showModal();
      chooser.scrollTop = 0;
    }
    function drawMarkers() {
      if (lastZoom === zoom && lastPlace === place) return;
      lastZoom = zoom;
      lastPlace = place;
      // Anchor each group at an actual location, keeping nearby hit areas apart.
      const groups = [];
      for (const p of places) {
        let nearest, distance = 32;
        for (const g of groups) {
          const d = Math.hypot((g[0][1] - p[1]) * 1280, (g[0][2] - p[2]) * 1800) * zoom;
          if (d < distance) { nearest = g; distance = d; }
        }
        if (nearest) nearest.push(p);
        else groups.push([p]);
      }
      const fragment = document.createDocumentFragment();
      for (const g of groups) {
        const anchor = g[0], multiple = g.length > 1;
        const marker = button("", (event) => {
          if (moved && event.detail) return;
          openMarker(g);
        }, "mapMarker");
        const names = g.map(p => p[0]);
        marker.dataset.places = JSON.stringify(names);
        marker.title = names.join("、");
        marker.setAttribute("aria-label", multiple ? "附近 " + g.length + " 个地点：" + marker.title : "定位" + anchor[0]);
        if (multiple) marker.setAttribute("aria-haspopup", "dialog");
        if (g.includes(place)) marker.setAttribute("aria-current", "true");
        marker.style.left = anchor[1] * 100 + "%";
        marker.style.top = anchor[2] * 100 + "%";
        marker.append(el("span", multiple ? g.length : ""));
        fragment.append(marker);
      }
      markers.replaceChildren(fragment);
    }
    const fit = () => Math.min(view.clientWidth / 1280, view.clientHeight / 1800);
    const clamp = (n, max) => Math.max(0, Math.min(max, n));
    function position(x, y) {
      const w = 1280 * zoom, h = 1800 * zoom;
      sheet.style.width = w + "px";
      sheet.style.height = h + "px";
      view.scrollLeft = clamp(x, w - view.clientWidth);
      view.scrollTop = clamp(y, h - view.clientHeight);
      drawMarkers();
      for (const b of controls.children)
        b.setAttribute("aria-pressed", String(b.dataset.level === (full ? "all" : String(zoom))));
    }
    function locate(p) {
      place = p;
      full = false;
      zoom = Math.max(1, zoom);
      caption.textContent = p[0] + (p[4] ? " · " + p[4] : "");
      pin.style.left = p[1] * 100 + "%";
      pin.style.top = p[2] * 100 + "%";
      position(p[1] * 1280 * zoom - view.clientWidth / 2,
               p[2] * 1800 * zoom - view.clientHeight / 2);
    }
    function scaleTo(level, x = view.clientWidth / 2, y = view.clientHeight / 2, dx = 0, dy = 0) {
      const old = zoom, next = Math.max(fit(), Math.min(2.5, level));
      const sx = (view.scrollLeft + x - sheet.offsetLeft) / old;
      const sy = (view.scrollTop + y - sheet.offsetTop) / old;
      full = next === fit();
      zoom = next;
      position(sx * zoom - x - dx, sy * zoom - y - dy);
    }
    for (const [name, level] of [["全图", "all"], ["0.5×", .5], ["1×", 1], ["1.5×", 1.5]]) {
      const b = button(name, () => scaleTo(level === "all" ? fit() : level));
      b.dataset.level = level;
      controls.append(b);
    }
    controls.append(button("回到标记", () => locate(place)));
    controls.classList.add("mapControls");
    const points = new Map();
    function gesture() {
      const [a,b=a] = points.values();
      return [(a.x+b.x)/2,(a.y+b.y)/2,Math.hypot(a.x-b.x,a.y-b.y)];
    }
    view.onpointerdown = (e) => {
      if (!ready || e.button !== 0 || points.size >= 2) return;
      if (!points.size) {
        moved = false;
        origin = e;
      } else moved = true;
      (e.target.closest(".mapMarker") || view).setPointerCapture(e.pointerId);
      points.set(e.pointerId, e);
      if (points.size === 2) {
        for (const id of points.keys()) view.setPointerCapture(id);
      }
    };
    view.onpointermove = (e) => {
      if (!points.has(e.pointerId)) return;
      if (Math.hypot(e.x - origin.x, e.y - origin.y) > 5) moved = true;
      const [x,y,d] = gesture();
      points.set(e.pointerId,e);
      const [nx,ny,nd] = gesture();
      if (d > 0 && nd > 0) {
        const rect = view.getBoundingClientRect();
        scaleTo(zoom * nd / d, x - rect.left, y - rect.top, nx - x, ny - y);
      } else {
        view.scrollBy(x - nx, y - ny);
      }
    };
    view.onpointerup = view.onpointercancel = (e) => points.delete(e.pointerId);
    view.onlostpointercapture = (e) => {
      if (!view.hasPointerCapture(e.pointerId)) points.delete(e.pointerId);
    };
    view.onkeydown = (e) => {
      if (e.ctrlKey || e.metaKey || e.altKey) return;
      if (["+", "=", "-"].includes(e.key)) {
        e.preventDefault();
        scaleTo(zoom * (e.key === "-" ? .8 : 1.25));
      }
    };
    function loadMap(retry = false) {
      ready = false;
      sheet.style.visibility = "hidden";
      status.hidden = false;
      status.textContent = "正在加载校园地图…";
      img.onerror = () => {
        status.textContent = "地图加载失败，请检查网络。";
        status.append(button("重新加载", () => loadMap(true)));
      };
      img.onload = async () => {
        try { await img.decode?.(); } catch {
          if (!img.naturalWidth) return img.onerror();
        }
        ready = true;
        sheet.style.visibility = "visible";
        status.hidden = true;
      };
      img.src = retry ? "./campus.png?retry=" + Date.now() : "./campus.png";
    }
    search.placeholder = "搜楼名、校门、校医院或餐厅";
    search.setAttribute("aria-label", "校园地点搜索");
    search.type = "search";
    search.oninput = () => {
      const q = search.value.trim().toUpperCase();
      matches.replaceChildren();
      const results = places.filter((p) => p[3].toUpperCase().includes(q));
      if (!results.length)
        matches.append(el("p", "未找到地点，试试楼名或简称。"));
      for (const p of results.slice(0, q ? 18 : 4))
        matches.append(
          button(p[0], () => {
            locate(p);
            search.blur();
          }),
        );
    };
    search.oninput();
    const credit = el("a", "© OpenStreetMap 贡献者 · ODbL");
    credit.href = "https://www.openstreetmap.org/copyright";
    credit.target = "_blank";
    credit.rel = "noopener noreferrer";
    panel.append(
      group(el("h2", "校园地图"), toggle),
      chooser,
      search,
      matches,
      caption,
      frame,
      controls,
      el("p", "点圆点定位，点数字选附近地点。可拖动、双指缩放。"),
      credit,
      el("h2", "餐厅与营业时间"),
      el("p", "来自学生手册，临时调整以现场为准。"),
    );
    locate(place);
    loadMap();
    const observer = new ResizeObserver(() => {
      if (full && view.clientWidth && view.clientHeight) scaleTo(fit());
    });
    observer.observe(view);
    stopMap = () => observer.disconnect();
    for (const [key, building, floor, name, hours] of dining) {
      const p = places.find((x) => x[0] === key);
      const b = button(
        "",
        () => {
          if (p) {
            locate(p);
            caption.scrollIntoView({ block: "start" });
          }
        },
        "weekRow",
      );
      b.append(
        el("b", name),
        el("span", building + " " + floor + " · " + hours),
      );
      panel.append(b);
    }
  }
  function prefs(rows) {
    panel.append(
      el("h2", "课表管理"),
      group(
        button(
          localCampus ? "教务账号登录" : "本机登录教务",
          () => {
            $("solo").click();
          },
          "active",
        ),
        button("导入与备份", () => $("manage").click()),
      ),
    );
    if (canEdit())
      panel.append(
        button("＋ 添加课程", () => edit("课程"), "tint"),
        el(
          "p",
          "点每日课表中的编辑按钮可修改单次课程。重新导入将覆盖本机修改。",
        ),
      );
    else panel.append(el("p", "配对或同步中的课表请在来源设备修改。"));
    if (rows.length)
      panel.append(
        button("导出 .ics 日历", () => exportCalendar(rows)),
        el("p", "按学校当地时间导出，可导入系统日历。"),
      );
    panel.append(
      el("h2", "主题色"),
      group(
        ...["朱红", "青松", "靛蓝"].map((t) =>
          button(t, () => persist(items, t), theme === t ? "active" : ""),
        ),
      ),
      el("h2", "本机数据"),
      el("p", "协和课表 · 网页版 1.0.69"),
      el(
        "p",
        "倒计时保存在本浏览器。清除本机数据会一并删除。",
      ),
    );
  }
  function draw() {
    const { state, focus, today } = read(),
      rows = state.rows || [];
    $("dayView").hidden = page !== "day";
    panel.hidden = page === "day";
    for (const b of $("tabs").children)
      b.setAttribute("aria-pressed", String(page === b.dataset.page));
    if (page === "day") {
      const agenda = $("agenda");
      agenda.replaceChildren();
      for (const r of items
        .filter((x) => !x.done && x.date === date(focus))
        .sort(order))
        agenda.append(
          button(
            [r.kind, r.time, r.name, r.room].filter(Boolean).join(" · "),
            () => edit(r.kind, r),
            "weekRow tint",
          ),
        );
      return;
    }
    stopMap?.();
    stopMap = null;
    panel.replaceChildren();
    if (page === "week") week(rows, focus);
    if (page === "study") study(rows, today);
    if (page === "campus") campus();
    if (page === "prefs") prefs(rows);
  }
  function selectPlanner(owner){
    storage=owner?defaultStorage+"."+owner:defaultStorage;
    const saved=JSON.parse(localStorage.getItem(storage)||"{}");
    items=Array.isArray(saved.items)?saved.items:[];
    theme=saved.theme||"朱红";
    paint();
    draw();
  }
  function clear() {
    localStorage.removeItem(storage);
    items = [];
    theme = "朱红";
    paint();
    home();
  }
  return { draw, editable, home, clear, selectPlanner,
    planner:()=>({items,theme}),
    replacePlanner:(value)=>persist(value.items,value.theme)
  };
}
