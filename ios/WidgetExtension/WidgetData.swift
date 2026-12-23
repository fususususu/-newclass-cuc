import Foundation
import WidgetKit

struct CampusTask: Decodable {
    let title: String
    let due: Double
    var date: Date { Date(timeIntervalSince1970: due / 1000) }
}

struct CampusEvent: Decodable {
    let title, date: String
    let end: String?
    let tentative: Bool
}

struct CampusWeather: Decodable {
    struct Payload: Decodable {
        struct Observation: Decodable {
            let time: String
            let temperature_2m: Double
            let weather_code, is_day: Int?
        }
        struct Daily: Decodable {
            let time: [String]
            let temperature_2m_min, temperature_2m_max: [Double?]
            let precipitation_probability_max: [Double?]?
        }
        let utc_offset_seconds: Int
        let current: Observation
        let daily: Daily
    }
    let fetchedAt: String
    let data: Payload

    private static func parse(_ raw: String) -> Date? {
        let pieces = raw.split(separator: "T")
        guard pieces.count == 2, let date = CampusClock.day(String(pieces[0])) else { return nil }
        return CampusClock.at(String(pieces[1]), on: date)
    }

    var observed: Date? { Self.parse(data.current.time) }
    var fetched: Date? { Self.parse(fetchedAt) }
    var freshUntil: Date? {
        guard let observed, let fetched else { return nil }
        return min(observed.addingTimeInterval(4500), fetched.addingTimeInterval(3600),
                   CampusClock.adding(1, to: CampusClock.calendar.startOfDay(for: observed)))
    }
    var expires: Date? { observed?.addingTimeInterval(86400) }

    var sky: String {
        switch data.current.weather_code ?? -1 {
        case 0: return "晴"
        case 1, 2: return "多云"
        case 3: return "阴"
        case 45, 48: return "雾"
        case 51...67, 80...82: return "雨"
        case 71...77, 85, 86: return "雪"
        case 95...99: return "雷雨"
        default: return "天气未知"
        }
    }

    func summary(at date: Date) -> (temperature: String, forecast: String, stamp: String)? {
        let daily = data.daily
        let temperature = data.current.temperature_2m
        guard data.utc_offset_seconds == 28800, let fetched, let observed, let expires,
              let freshUntil, fetched <= date, observed <= date, date < expires,
              (-90...65).contains(temperature),
              let index = daily.time.firstIndex(where: { CampusClock.day($0) == CampusClock.calendar.startOfDay(for: date) }),
              daily.temperature_2m_min.indices.contains(index), daily.temperature_2m_max.indices.contains(index),
              let low = daily.temperature_2m_min[index], let high = daily.temperature_2m_max[index],
              low >= -90, high <= 65, low <= high else { return nil }
        var forecast = "今日 \(Int(low.rounded()))~\(Int(high.rounded()))°C"
        if let rain = daily.precipitation_probability_max, rain.indices.contains(index),
           let value = rain[index], (0...100).contains(value) {
            forecast += " · 降水 \(Int(value.rounded()))%"
        }
        let stamp = CampusClock.monthDay(observed) + " " + CampusClock.time(observed)
        return ("\(Int(temperature.rounded()))°C · \(sky)", forecast, stamp + (date < freshUntil ? " 观测" : " 缓存"))
    }
}

struct CampusCatProjection: Decodable {
    let state: String
    let nickname, role: String?
    let fish, level: Int?
    let labels, festivals, art: [String: String]?
    let vacations: [[String]]?

    private func dayKey(_ date: Date) -> String {
        let day = CampusClock.calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }

    func scene(at now: Date, schedule: CampusSchedule?) -> String {
        var activeEnd: Date?
        var next: Date?
        for course in schedule?.lessons(on: now) ?? [] {
            guard let start = course.start, let end = course.end, end > now else { continue }
            if start <= now { activeEnd = min(activeEnd ?? end, end) }
            else { next = min(next ?? start, start) }
        }
        if let activeEnd { return activeEnd.timeIntervalSince(now) <= 600 ? "desk" : "reading" }
        if let next, next.timeIntervalSince(now) <= 3600 { return "bag" }
        let hour = CampusClock.calendar.component(.hour, from: now)
        if hour >= 21 || hour < 6 { return "night" }
        let today = dayKey(now)
        if next == nil, vacations?.contains(where: { $0.count == 2 && $0[0] <= today && today <= $0[1] }) == true {
            return "vacation"
        }
        switch hour {
        case 6, 7: return "stretch"
        case 11, 12, 17, 18: return "meal"
        case 14...16, 19, 20: return "study"
        default: return "asleep"
        }
    }

    func decorations(at now: Date, weather: CampusWeather?) -> String {
        let day = dayKey(now)
        let fallback = ["01-01": "新年小灯笼", "09-10": "教师节小花", "05-01": "节日蝴蝶结", "10-01": "节日蝴蝶结"]
        let holiday = festivals?[day] ?? fallback[String(day.suffix(5))] ?? ""
        guard let weather, let until = weather.freshUntil, now < until, weather.summary(at: now) != nil else { return holiday }
        let observation = weather.data.current
        let accessory: String
        switch observation.weather_code ?? -1 {
        case 51, 53, 55, 61, 63, 65, 80...82, 95, 96, 99: accessory = "撑起小伞"
        case 56, 57, 66, 67, 71, 73, 75, 77, 85, 86: accessory = "围上围巾"
        default:
            if observation.temperature_2m <= 5 { accessory = "围上围巾" }
            else if observation.temperature_2m >= 30 { accessory = "摇扇纳凉" }
            else if observation.weather_code == 0 && observation.is_day != 0 { accessory = "晒太阳" }
            else { accessory = "" }
        }
        return [holiday, accessory].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct CampusSnapshot {
    var cat: CampusCatProjection?
    var schedule: CampusSchedule?
    var weather: CampusWeather?
    var tasks: [CampusTask] = []
    var events: [CampusEvent] = []
    var scheduleError = false
    var preview = false

    init(_ kind: CampusKind) {
        if kind == .cat {
            cat = CampusProjection.cat.read(CampusCatProjection.self)
            guard cat?.state == "ready" else { return }
        }
        switch kind {
        case .schedule, .nextClass, .week, .combined, .cat:
            schedule = CampusProjection.schedule.read(CampusSchedule.self)
            scheduleError = CampusProjection.scheduleError.read(Bool.self) ?? false
        default: break
        }
        if kind == .weather || kind == .combined || kind == .cat {
            weather = CampusProjection.weather.read(CampusWeather.self)
        }
        if kind == .tasks || kind == .combined {
            tasks = (CampusProjection.tasks.read([CampusTask].self) ?? [])
                .filter { $0.due > 0 }.sorted { $0.due < $1.due }
        }
        if kind == .countdown {
            events = (CampusProjection.countdowns.read([CampusEvent].self) ?? []).sorted { $0.date < $1.date }
        }
    }

    init(previewAt now: Date) {
        preview = true
        let calendar = CampusClock.calendar
        let day = calendar.dateComponents([.year, .month, .day], from: now)
        let today = String(format: "%04d-%02d-%02d", day.year ?? 2026, day.month ?? 1, day.day ?? 1)
        let examples = ["高等数学", "大学英语", "电路基础", "实验课", "程序设计"]
        schedule = CampusSchedule(semesterStart: today, maxWeek: 18, courses: examples.enumerated().map { i, title in
            CampusSchedule.Course(name: title, room: "教学楼 30\(i + 1)", section: "1–2 节", startTime: "08:00",
                                  endTime: "09:40", day: i + 1, start: 1, weeks: [])
        })
        tasks = [CampusTask(title: "提交实验报告", due: now.addingTimeInterval(3600).timeIntervalSince1970 * 1000)]
        events = [CampusEvent(title: "校运会", date: today, end: nil, tentative: false)]
    }
}

struct CampusEntry: TimelineEntry {
    let date: Date
    let snapshot: CampusSnapshot
}

struct CampusProvider: TimelineProvider {
    let kind: CampusKind

    func placeholder(in context: Context) -> CampusEntry {
        let now = Date()
        return CampusEntry(date: now, snapshot: CampusSnapshot(previewAt: now))
    }

    func getSnapshot(in context: Context, completion: @escaping (CampusEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : CampusEntry(date: Date(), snapshot: CampusSnapshot(kind)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CampusEntry>) -> Void) {
        let now = Date()
        let snapshot = CampusSnapshot(kind)
        let tomorrow = CampusClock.adding(1, to: CampusClock.calendar.startOfDay(for: now))
        var dates: Set<Date> = [now, tomorrow]
        func include(_ date: Date?) {
            if let date, date > now, date < tomorrow { dates.insert(date) }
        }
        if snapshot.cat?.state == "ready" {
            for hour in [6, 8, 11, 13, 14, 17, 19, 21] {
                include(CampusClock.at("\(hour):00", on: now))
            }
        }
        for course in snapshot.schedule?.lessons(on: now) ?? [] {
            if kind == .cat {
                include(course.start?.addingTimeInterval(-3600))
                include(course.end?.addingTimeInterval(-600))
            }
            include(course.start)
            include(course.end)
        }
        for task in snapshot.tasks.prefix(8) { include(task.date) }
        include(snapshot.weather?.freshUntil)
        include(snapshot.weather?.expires)
        let entries = dates.sorted().map { CampusEntry(date: $0, snapshot: snapshot) }
        completion(Timeline(entries: entries, policy: .after(tomorrow)))
    }
}
