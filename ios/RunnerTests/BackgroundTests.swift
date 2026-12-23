import Foundation
import XCTest
@testable import Runner

final class BackgroundTests: XCTestCase {
    func testMigrationPreservesOnlySyncStateAndCanRunAgain() throws {
        let suite = "BackgroundTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let old = "newclass.reminders."
        let due = Date(timeIntervalSince1970: 1_800_000_000)
        defaults.set(due, forKey: old + "periodicDate")
        defaults.set("success", forKey: old + "lastResult")
        defaults.set(due.addingTimeInterval(-600), forKey: old + "pickupDate")
        for field in ["options", "snapshots", "armed", "readings"] {
            defaults.set(["example": true], forKey: old + field)
        }
        defaults.set(true, forKey: "widget.courseActivity.enabled")
        defaults.set("keep", forKey: "unrelated")

        XCTAssertTrue(LegacyCleanup.migrate(defaults))
        XCTAssertEqual(defaults.object(forKey: IOSBackground.prefix + "periodicDate") as? Date, due)
        XCTAssertEqual(defaults.string(forKey: IOSBackground.prefix + "lastResult"), "success")
        XCTAssertFalse(defaults.dictionaryRepresentation().keys.contains { $0.hasPrefix(old) })
        XCTAssertNil(defaults.object(forKey: "widget.courseActivity.enabled"))
        XCTAssertEqual(defaults.string(forKey: "unrelated"), "keep")

        defaults.set("failed", forKey: IOSBackground.prefix + "lastResult")
        defaults.set("success", forKey: old + "lastResult")
        XCTAssertFalse(LegacyCleanup.migrate(defaults))
        XCTAssertEqual(defaults.string(forKey: IOSBackground.prefix + "lastResult"), "failed")
    }

    func testWeatherDemandIncludesOnlyActiveCatWidgets() {
        let active = CampusCatState(state: "ready")
        XCTAssertTrue(CampusCatState.needsWeather(["newclass.cat"], cat: active))
        XCTAssertFalse(CampusCatState.needsWeather(["newclass.cat"], cat: CampusCatState(state: "disabled")))
        XCTAssertFalse(CampusCatState.needsWeather(["newclass.cat"], cat: nil))
        XCTAssertFalse(CampusCatState.needsWeather(["newclass.schedule"], cat: active))
        XCTAssertTrue(CampusCatState.needsWeather(["newclass.combined"], cat: nil))
        XCTAssertTrue(CampusCatState.needsWeather(["newclass.weather"], cat: nil))
    }

    func testEngineLockSkipsDetachedWaitersAndHandsOffOnExpiry() {
        let lock = EngineLock()
        let first = UUID(), expired = UUID(), next = UUID(), last = UUID()
        var granted: [UUID] = []
        for id in [first, expired, next, last] {
            lock.acquire(id) { value in
                XCTAssertEqual(value as? Bool, true)
                granted.append(id)
            }
        }
        lock.release(expired, detach: true)
        lock.release(last)
        XCTAssertEqual(granted, [first])
        lock.release(first, detach: true)
        XCTAssertEqual(granted, [first, next])
        lock.release(first)
        XCTAssertEqual(granted, [first, next])
        lock.release(next)
        XCTAssertEqual(granted, [first, next, last])
    }

    func testCountdownRetainsFixedTargetWhenRenderingIsDelayed() throws {
        let day = try XCTUnwrap(CampusClock.day("2026-12-14"))
        let start = try XCTUnwrap(CampusClock.at("08:00", on: day))
        let end = try XCTUnwrap(CampusClock.at("09:40", on: day))
        let lesson = CampusLesson(name: "数学", room: "", section: "", start: start, end: end)
        let before = start.addingTimeInterval(-60)
        let early = try XCTUnwrap(lesson.countdown(at: before, renderedAt: day))
        XCTAssertEqual(early.interval, before...start)
        let stale = try XCTUnwrap(lesson.countdown(at: before, renderedAt: start))
        XCTAssertEqual(stale.label, "08:00 上课")
        XCTAssertNil(stale.interval)
        let active = try XCTUnwrap(lesson.countdown(at: start, renderedAt: start))
        XCTAssertEqual(active.interval, start...end)
        let late = try XCTUnwrap(lesson.countdown(at: start, renderedAt: end.addingTimeInterval(1)))
        XCTAssertEqual(late.label, "09:40 下课")
        XCTAssertNil(late.interval)
        XCTAssertNil(lesson.countdown(at: end, renderedAt: start)?.interval)
    }

    func testScheduleUsesEntryDateForLessonsAndOnlyFetchedAtForDataTime() throws {
        let data = Data("""
        {"semesterStart":"2026-12-14","maxWeek":18,"fetchedAt":1797177600000,
         "courses":[{"name":"数学","room":"A","section":"1–2","day":1,"start":1,
                     "startTime":"08:00","endTime":"09:40","weeks":[1]}]}
        """.utf8)
        var schedule = try JSONDecoder().decode(CampusSchedule.self, from: data)
        let entry = try XCTUnwrap(CampusClock.day("2026-12-14"))
        XCTAssertEqual(schedule.lessons(on: entry).first?.period, "08:00–09:40")
        XCTAssertEqual(schedule.dataDate, Date(timeIntervalSince1970: 1_797_177_600))
        schedule.fetchedAt = nil
        XCTAssertNil(schedule.dataDate)
        XCTAssertEqual(schedule.lessons(on: entry).count, 1)
    }
}
