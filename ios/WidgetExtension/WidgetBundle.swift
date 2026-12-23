import SwiftUI
import WidgetKit

enum CampusKind: String {
    case schedule, nextClass, week, weather, combined, tasks, countdown, cat

    var title: String {
        switch self {
        case .schedule: return "今日课表"
        case .nextClass: return "下一节课"
        case .week: return "完整周课表"
        case .weather: return "校园天气"
        case .cat: return "校园橘猫"
        case .combined: return "校园综合"
        case .tasks: return "作业与待办"
        case .countdown: return "校历倒计时"
        }
    }

    var symbol: String {
        switch self {
        case .schedule: return "book.fill"
        case .nextClass: return "clock.fill"
        case .week: return "calendar"
        case .weather: return "cloud.sun.fill"
        case .cat: return "pawprint.fill"
        case .combined: return "graduationcap.fill"
        case .tasks: return "checklist"
        case .countdown: return "hourglass"
        }
    }

    var destination: String {
        switch self {
        case .week: return "week"
        case .cat: return "cat"
        case .tasks: return "tasks"
        case .countdown: return "calendar"
        default: return "schedule"
        }
    }

    var families: [WidgetFamily] {
        switch self {
        case .week: return [.systemLarge]
        case .combined: return [.systemMedium, .systemLarge]
        case .weather, .nextClass, .cat: return [.systemSmall, .systemMedium]
        default: return [.systemSmall, .systemMedium, .systemLarge]
        }
    }
}

private struct CampusWidget: Widget {
    let kind: CampusKind

    init() { self.init(kind: .schedule) }
    init(kind: CampusKind) { self.kind = kind }

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "newclass.\(kind.rawValue)", provider: CampusProvider(kind: kind)) { entry in
            CampusCard(kind: kind, entry: entry)
                .widgetURL(URL(string: "newclass://\(kind.destination)"))
        }
        .configurationDisplayName(Text(kind.title))
        .description(Text("查看\(kind.title)，点按打开 newclass。"))
        .supportedFamilies(kind.families)
    }
}

// The iOS 15 bundle builder accepts up to five children per block.
private struct ScheduleWidgets: WidgetBundle {
    var body: some Widget {
        CampusWidget(kind: .schedule)
        CampusWidget(kind: .nextClass)
        CampusWidget(kind: .week)
        CampusWidget(kind: .combined)
    }
}

private struct LifeWidgets: WidgetBundle {
    var body: some Widget {
        CampusWidget(kind: .weather)
        CampusWidget(kind: .cat)
        CampusWidget(kind: .tasks)
        CampusWidget(kind: .countdown)
    }
}

@main
struct NewClassWidgets: WidgetBundle {
    var body: some Widget {
        ScheduleWidgets().body
        LifeWidgets().body
    }
}
