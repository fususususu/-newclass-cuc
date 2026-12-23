import SwiftUI
import UIKit
import WidgetKit

struct CampusCard: View {
    let kind: CampusKind
    let entry: CampusEntry
    @Environment(\.widgetFamily) private var family
    private var large: Bool { family == .systemLarge }
    private var small: Bool { family == .systemSmall }
    private var data: CampusSnapshot { entry.snapshot }
    private var now: Date { entry.date }
    private var accent: Color {
        switch kind {
        case .countdown, .cat: return .orange
        case .weather, .week: return .blue
        case .tasks, .nextClass: return .indigo
        default: return .teal
        }
    }

    private var paper: some View {
        LinearGradient(colors: [accent.opacity(0.13), accent.opacity(0.025)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    @ViewBuilder var body: some View {
        if #available(iOS 17.0, *) {
            content.containerBackground(for: .widget) { paper }
        } else {
            content.padding(13).background(paper)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: large ? 8 : 5) {
            HStack {
                Label(kind.title, systemImage: kind.symbol).foregroundColor(accent)
                Spacer(minLength: 2)
                if !small {
                    if kind == .week, let schedule = data.schedule {
                        let week = schedule.week(on: now)
                        Text(week > 0 && week <= schedule.maxWeek ? "第 \(week) 周" : "非教学周")
                    } else {
                        Text("显示 \(CampusClock.monthDay(now)) \(CampusClock.time(now))")
                    }
                }
            }
            .font(.subheadline.bold())
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            switch kind {
            case .schedule: schedule
            case .nextClass: nextClass
            case .week: week
            case .weather: weather
            case .cat: cat
            case .combined: combined
            case .tasks: planner(tasks: true)
            case .countdown: planner(tasks: false)
            }
            if kind != .cat, let stamp = data.schedule?.dataDate {
                Text("课表数据 \(CampusClock.monthDay(stamp)) \(CampusClock.time(stamp))")
                    .font(.caption2).foregroundColor(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .font(.caption)
        .minimumScaleFactor(0.8)
        .privacySensitive()
    }

    private func empty(_ message: String) -> some View {
        Text(message).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func lessonRow(_ lesson: CampusLesson, tomorrow: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(lesson.name).font(.subheadline.bold()).lineLimit(1)
            Text((tomorrow ? "明天 " : "") + lesson.period + (lesson.room.isEmpty ? "" : " · \(lesson.room)"))
                .foregroundColor(.secondary).lineLimit(small ? 2 : 1)
        }
    }

    @ViewBuilder private var schedule: some View {
        if let schedule = data.schedule {
            let today = schedule.lessons(on: now).filter { ($0.end ?? .distantFuture) > now }
            let tomorrow = today.isEmpty
            let list = tomorrow ? schedule.lessons(on: CampusClock.adding(1, to: now)) : today
            let limit = kind == .combined || small ? 1 : large ? 5 : 2
            if list.isEmpty {
                empty("今明两天没有剩余课程")
            } else {
                ForEach(Array(list.prefix(limit).indices), id: \.self) { i in
                    lessonRow(list[i], tomorrow: tomorrow)
                }
                if let boundary = list.first?.countdown(at: now, renderedAt: Date()) {
                    HStack(spacing: 4) {
                        Text(boundary.label).layoutPriority(1)
                        if #available(iOSApplicationExtension 16.0, *), let interval = boundary.interval {
                            Text(timerInterval: interval, pauseTime: interval.upperBound, countsDown: true)
                        }
                    }.monospacedDigit().lineLimit(1).foregroundColor(accent)
                }
            }
        } else {
            empty("打开应用同步课表")
        }
        if data.scheduleError { Text("课表同步失败").foregroundColor(.orange) }
    }

    @ViewBuilder private var nextClass: some View {
        if let next = data.schedule?.next(after: now), let at = next.start {
            Text(next.name).font(.headline).lineLimit(2)
            Text(CampusClock.monthDay(at) + " · " + next.period).monospacedDigit()
            Text(next.room).foregroundColor(.secondary).lineLimit(1)
        } else {
            empty(data.schedule == nil ? "打开应用同步课表" : "暂无后续课程")
        }
    }

    @ViewBuilder private var week: some View {
        if let schedule = data.schedule {
            let days = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
            let monday = CampusClock.monday(now)
            ForEach(days.indices, id: \.self) { index in
                let lessons = schedule.lessons(on: CampusClock.adding(index, to: monday))
                let today = index + 1 == CampusClock.weekday(now)
                HStack(spacing: 8) {
                    Text(days[index]).bold().foregroundColor(today ? accent : .secondary)
                    Text(lessons.isEmpty ? "—" : lessons.map { $0.name }.joined(separator: " · "))
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(today ? accent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6))
            }
        } else {
            empty("打开应用同步课表")
        }
    }

    @ViewBuilder private var cat: some View {
        if let value = data.cat, value.state == "ready" {
            let pose = value.scene(at: now, schedule: data.schedule)
            let decorations = value.decorations(at: now, weather: data.weather)
            let title = "\(value.nickname ?? "小橘") · Lv.\(value.level ?? 1)"
            let scene = value.labels?[pose] ?? "陪你上学"
            let growth = "\(value.role ?? "橘子") · 小鱼干 × \(value.fish ?? 0)"
            let picture = Group {
                if let encoded = value.art?[pose], encoded.count <= 65536,
                   let bytes = Data(base64Encoded: encoded), let image = UIImage(data: bytes) {
                    Image(uiImage: image).resizable().scaledToFit()
                } else {
                    Image(systemName: "pawprint.fill").resizable().scaledToFit().foregroundColor(accent)
                }
            }.accessibilityHidden(true)
            if small {
                VStack(spacing: 2) {
                    picture
                    Text(title).bold()
                    Text(scene)
                    Text(decorations.isEmpty ? growth : decorations).font(.caption2).foregroundColor(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).lineLimit(1)
            } else {
                HStack(spacing: 12) {
                    picture.frame(maxWidth: 100)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.headline)
                        Text(scene)
                        if !decorations.isEmpty { Text(decorations).foregroundColor(accent) }
                        Text(growth).foregroundColor(.secondary)
                    }.lineLimit(1)
                }.frame(maxHeight: .infinity)
            }
        } else if data.preview {
            Image(systemName: "pawprint.fill").font(.largeTitle).foregroundColor(accent)
            Text("小橘 · Lv.2").bold()
            Text("自习中 · 记笔记")
        } else {
            empty(data.cat?.state == "disabled" ? "养成已关闭，点按打开猫咪小屋" : "点按打开猫咪小屋")
        }
    }

    @ViewBuilder private var weather: some View {
        if let value = data.weather?.summary(at: now) {
            Text(value.temperature).font(.headline).lineLimit(1)
            Text(value.forecast).lineLimit(2)
            Text(value.stamp).foregroundColor(.secondary).lineLimit(1)
        } else if data.preview {
            Text("23°C · 多云").font(.headline)
            Text("今日 16~25°C · 降水 20%")
        } else {
            empty("打开今日页更新校园天气")
        }
        Text("Open-Meteo").font(.caption2).foregroundColor(.secondary)
    }

    private struct Row {
        let title, detail: String
        var overdue = false
    }

    private func rows(tasks: Bool) -> [Row] {
        let today = CampusClock.calendar.startOfDay(for: now)
        if tasks {
            return data.tasks.map { task in
                let stamp = CampusClock.monthDay(task.date) + " " + CampusClock.time(task.date)
                let late = task.date <= now
                return Row(title: task.title, detail: (late ? "已逾期 · " : "截止 ") + stamp, overdue: late)
            }
        }
        return data.events.compactMap { event in
            guard let start = CampusClock.day(event.date), let end = CampusClock.day(event.end ?? event.date),
                  end >= today, end >= start else { return nil }
            let days = CampusClock.calendar.dateComponents([.day], from: today, to: start).day ?? 0
            let detail = days < 0 ? "进行中 · 至 \(CampusClock.monthDay(end))" :
                days == 0 ? "就是今天" : "还有 \(days) 天 · \(CampusClock.monthDay(start))"
            return Row(title: event.title + (event.tentative ? "（暂定）" : ""), detail: detail)
        }
    }

    @ViewBuilder private func planner(tasks: Bool) -> some View {
        let list = rows(tasks: tasks)
        let count = min(list.count, kind == .combined || small ? 1 : large ? 6 : 2)
        if list.isEmpty {
            empty(tasks ? "没有未完成的待办" : "暂无校历事件")
        }
        ForEach(0..<count, id: \.self) { i in
            VStack(alignment: .leading, spacing: 2) {
                Text(list[i].title).font(.subheadline.bold()).lineLimit(small ? 2 : 1)
                Text(list[i].detail).foregroundColor(list[i].overdue ? .red : .secondary).lineLimit(small ? 2 : 1)
            }
        }
    }

    private var combined: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) { schedule }.frame(maxWidth: .infinity, alignment: .leading)
                Divider()
                VStack(alignment: .leading, spacing: 3) { weather }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if large {
                Divider()
                if let url = URL(string: "newclass://tasks") {
                    Link(destination: url) {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("待办", systemImage: "checklist").foregroundColor(accent)
                            planner(tasks: true)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }
}
