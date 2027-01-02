const day = (s) => s.slice(0, 10),
  time = (s) => s.slice(11, 16);
const beijing = (stamp) => new Date(stamp + 28800000).toISOString();
const templates = () => ({
  version: 1,
  items: {
    appearance: {
      palette: "sky",
      layout: ["weather", "timer", "agenda", "tasks", "calendar", "briefing"],
      background: {
        enabled: false,
        x: 0.5,
        y: 0.5,
        zoom: 1,
        brightness: 0,
        blur: 0,
        opacity: 0.85,
      },
    },
    preferences: {
      mode: "school",
      profiles: {},
      weekends: true,
      room: true,
      teacher: false,
      note: true,
      opacity: 1,
    },
  },
});
const themeCodes = { 朱红: "sakura", 青松: "mint", 靛蓝: "sky" };
const kinds = { tasks: "作业", exams: "考试" };
export function plannerPort(scope, source, saved) {
  const { items, theme } = source;
  if (scope === "preferences") {
    const prefs = structuredClone(saved || templates());
    const current = prefs.items.appearance.palette;
    if (({ mint: "青松", sky: "靛蓝" }[current] || "朱红") !== theme)
      prefs.items.appearance.palette = themeCodes[theme] || "sky";
    return prefs;
  }
  const rows = items.filter((x) => x.kind === kinds[scope]);
  if (scope === "tasks")
    return {
      items: rows.map((x) => {
        const old = x.native || {};
        const due = Date.parse(
          x.date + "T" + (x.time || "00:00") + ":00+08:00",
        );
        return {
          ...old,
          id: x.uid,
          title: x.name,
          due,
          weekly: !!old.weekly && !x.done,
          completedAt: x.done ? x.completed || old.completedAt || due : null,
          note: x.room || "",
          course: old.course || null,
          images: [],
          documents: [],
          priority: old.priority || "normal",
          subtasks: old.subtasks || [],
        };
      }),
    };
  return {
    schema: 1,
    preferences: saved?.preferences || {},
    choices: saved?.choices || {},
    manual: rows.map((x) => {
      const old = x.native || {},
        mins = x.time
          ? Number(x.time.slice(0, 2)) * 60 + Number(x.time.slice(3))
          : null;
      const duration = old.end && old.start != null ? old.end - old.start : 90;
      return {
        ...old,
        id: x.uid,
        course: x.name,
        term: old.term || "",
        kind: old.kind || "normal",
        day: x.date + "T00:00:00.000",
        start: mins,
        end: mins == null ? null : Math.min(mins + duration, 1439),
        room: x.room || "",
        audience: old.audience || "",
        url: old.url || "",
        updated: old.updated || x.date + "T00:00:00.000",
        manual: true,
      };
    }),
  };
}
export function receivePlanner(scope, source, data) {
  if (scope === "preferences") {
    const code = data.items.appearance.palette;
    return { ...source, theme: { mint: "青松", sky: "靛蓝" }[code] || "朱红" };
  }
  const other = source.items.filter((x) => x.kind !== kinds[scope]);
  const restored =
    scope === "tasks"
      ? data.items.map((t) => {
          const iso = beijing(t.due);
          return {
            native: t,
            uid: t.id,
            kind: "作业",
            name: t.title,
            date: day(iso),
            time: time(iso),
            done: t.completedAt != null,
            room: t.note || "",
          };
        })
      : data.manual.map((e) => {
          if (!e.manual || !e.day) throw Error("考试日期待确认");
          const stamp =
            e.start == null
              ? ""
              : new Date(e.start * 60000).toISOString().slice(11, 16);
          return {
            native: e,
            uid: e.id,
            kind: "考试",
            name: e.course,
            date: day(e.day),
            time: stamp,
            room: e.room,
            done: false,
          };
        });
  return { ...source, items: other.concat(restored) };
}
