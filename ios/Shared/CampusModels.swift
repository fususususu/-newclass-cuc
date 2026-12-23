import Foundation

// File names are fixed here, never derived from channel input. An atomic
// replacement keeps the extension from reading a half-written schedule.
enum CampusProjection: String {
    case schedule = "today_schedule_json"
    case tasks = "planner_tasks"
    case countdowns = "planner_countdowns"
    case weather
    case cat = "campus_cat_v1"
    case scheduleError = "schedule_error"

    var file: URL? {
        IOSGroup.container?.appendingPathComponent("widget-\(rawValue).json")
    }

    func read<T: Decodable>(_ type: T.Type) -> T? {
        guard let url = file, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

struct CampusCatState: Decodable {
    let state: String

    static func needsWeather(_ kinds: [String], cat: @autoclosure () -> CampusCatState?) -> Bool {
        if kinds.contains("newclass.weather") || kinds.contains("newclass.combined") { return true }
        return kinds.contains("newclass.cat") && cat()?.state == "ready"
    }
}

enum CampusClock {
    static var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return result
    }

    static func day(_ value: String) -> Date? {
        let parts = value.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1900...2200).contains(parts[0]),
              (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func at(_ time: String, on date: Date) -> Date? {
        let parts = time.split(separator: ":")
        guard parts.count >= 2, let h = Int(parts[0]), let m = Int(parts[1]),
              (0...23).contains(h), (0...59).contains(m) else { return nil }
        return calendar.date(bySettingHour: h, minute: m, second: 0, of: date)
    }

    static func adding(_ days: Int, to date: Date) -> Date {
        calendar.date(byAdding: .day, value: days, to: date) ?? date
    }

    static func weekday(_ date: Date) -> Int {
        (calendar.component(.weekday, from: date) + 5) % 7 + 1
    }

    static func monday(_ date: Date) -> Date {
        adding(1 - weekday(date), to: calendar.startOfDay(for: date))
    }

    static func time(_ date: Date) -> String {
        let clock = calendar
        return String(format: "%02d:%02d", clock.component(.hour, from: date), clock.component(.minute, from: date))
    }

    static func monthDay(_ date: Date) -> String {
        let clock = calendar
        return "\(clock.component(.month, from: date))/\(clock.component(.day, from: date))"
    }
}

struct CampusLesson {
    let name: String
    let room: String
    let section: String
    let start: Date?
    let end: Date?

    var period: String {
        guard let start, let end else { return section }
        return "\(CampusClock.time(start))–\(CampusClock.time(end))"
    }

    // WidgetKit can render a future entry early or keep an old one past its boundary.
    // Keep the entry's absolute target visible even when the timer cannot run.
    func countdown(at entry: Date, renderedAt now: Date) -> (label: String, interval: ClosedRange<Date>?)? {
        guard let start, let end, start < end else { return nil }
        let target = entry < start ? start : end
        let label = CampusClock.time(target) + (entry < start ? " 上课" : " 下课")
        let from = max(entry, now)
        return (label, from < target ? from...target : nil)
    }
}

struct CampusSchedule: Decodable {
    struct Course: Decodable {
        let name, room, section, startTime, endTime: String
        let day, start: Int
        let weeks: [Int]

        func lesson(on date: Date) -> CampusLesson {
            let from = CampusClock.at(startTime, on: date)
            let to = CampusClock.at(endTime, on: date)
            let invalid = (from ?? .distantPast) >= (to ?? .distantFuture)
            return CampusLesson(name: name, room: room, section: section,
                                start: invalid ? nil : from, end: invalid ? nil : to)
        }
    }

    let semesterStart: String
    let maxWeek: Int
    let courses: [Course]
    var fetchedAt: Double?

    var dataDate: Date? {
        guard let fetchedAt, fetchedAt > 0, fetchedAt.isFinite else { return nil }
        return Date(timeIntervalSince1970: fetchedAt / 1000)
    }

    func week(on date: Date) -> Int {
        guard let first = CampusClock.day(semesterStart) else { return 0 }
        let difference = CampusClock.calendar.dateComponents([.day], from: CampusClock.monday(first),
                                                             to: CampusClock.monday(date)).day ?? 0
        return difference / 7 + 1
    }

    func lessons(on date: Date) -> [CampusLesson] {
        let number = week(on: date)
        guard number > 0, number <= maxWeek else { return [] }
        let day = CampusClock.weekday(date)
        return courses.filter { $0.day == day && ($0.weeks.isEmpty || $0.weeks.contains(number)) }
            .sorted { $0.start < $1.start }.map { $0.lesson(on: date) }
    }

    func next(after now: Date) -> CampusLesson? {
        let number = week(on: now)
        guard number <= maxWeek else { return nil }
        let monday = CampusClock.monday(now)
        let weekday = CampusClock.weekday(now)
        var result: CampusLesson?
        for course in courses where (1...7).contains(course.day) {
            let passed = course.day < weekday || (course.day == weekday &&
                (CampusClock.at(course.startTime, on: now) ?? .distantPast) <= now)
            let earliest = max(1, passed ? number + 1 : number)
            let candidate = course.weeks.isEmpty ? earliest : course.weeks.filter { $0 >= earliest }.min()
            guard let week = candidate, week <= min(104, maxWeek) else { continue }
            let date = CampusClock.adding((week - number) * 7 + course.day - 1, to: monday)
            let lesson = course.lesson(on: date)
            if let at = lesson.start, at > now, at < (result?.start ?? .distantFuture) { result = lesson }
        }
        return result
    }
}
