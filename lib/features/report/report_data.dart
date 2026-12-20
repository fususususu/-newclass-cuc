import 'dart:math' as math;

import '../../core/models/electricity_history.dart';
import '../../core/models/schedule_data.dart';
import '../../core/schedule/schedule_lessons.dart';
import '../../core/schedule/schedule_statistics.dart';
import '../calendar/calendar_data.dart' show daysBetween, localDay;
import '../tasks/task_model.dart';

DateTime _after(DateTime end) => DateTime(end.year, end.month, end.day + 1);

/// Only stored occurrences count. A recurring task is already split by
/// TaskStore, including the separately actionable missed occurrences.
class ReportTasks {
  ReportTasks(
    Iterable<TaskItem> items,
    String semester,
    DateTime start,
    DateTime end,
    DateTime now,
  ) {
    final until = _after(end);
    for (final item in items) {
      if (item.due.isBefore(start) || !item.due.isBefore(until)) continue;
      if (item.course != null && item.course!.semester != semester) continue;
      total++;
      if (item.course != null) linked++;
      final completed = item.completedAt;
      if (completed != null && !completed.isAfter(now)) {
        done++;
        if (item.course != null) linkedDone++;
        if (!completed.isAfter(item.due)) onTime++;
      } else if (item.due.isBefore(now)) {
        overdue++;
      }
    }
  }

  int total = 0, linked = 0, linkedDone = 0, done = 0, onTime = 0, overdue = 0;
  int get upcoming => total - done - overdue;
}

/// Coverage is the duration of accepted drops, never the distance between
/// the oldest and newest sample. A repeated poll isn't a new meter reading.
class ReportPower {
  ReportPower(
    ElectricityHistory history,
    DateTime start,
    DateTime end,
    DateTime now,
  ) {
    final until = _after(end);
    final stop = now.isBefore(until) ? now : until;
    if (!stop.isAfter(start) || history.roomKey == null) return;
    final days = <DateTime>{};
    var amount = 0.0;
    for (final change in history.changes) {
      final at = change.detectedAt;
      if (change.before.firstSeen.isBefore(start) ||
          !at.isBefore(until) ||
          at.isAfter(now)) {
        continue;
      }
      if (change.missingData ||
          change.elapsed > ElectricityHistory.maxGap ||
          change.elapsed <= Duration.zero ||
          !change.delta.isFinite ||
          change.before.degree < 0 ||
          change.after.degree < 0) {
        gaps++;
        continue;
      }
      if (change.possibleRecharge) {
        rises++;
        continue;
      }
      if (change.delta >= 0) continue;
      drops++;
      days.add(localDay(at));
      amount -= change.delta;
      covered += change.elapsed;
    }
    coverage = covered.inMicroseconds / stop.difference(start).inMicroseconds;
    // Same minimum evidence as ElectricityHistory.estimate. This is a
    // historical subtotal, so it doesn't have to predict a current balance.
    if (days.length >= 3 &&
        covered >= const Duration(days: 3) &&
        amount.isFinite) {
      decrease = amount;
    }
  }

  int gaps = 0, rises = 0, drops = 0;
  Duration covered = Duration.zero;
  double coverage = 0;
  double? decrease;
}

typedef RankedCourse = ({String? name, int sessions});

/// Project to a minimal display model before either preview or PNG rendering.
/// No teacher, room, account, note, task text or raw reading is retained.
class SemesterReportData {
  SemesterReportData({
    required ScheduleData schedule,
    required DateTime semesterStart,
    required DateTime now,
    SchoolTerm? official,
    Iterable<TaskItem>? tasks,
    ElectricityHistory? history,
    bool showCourseNames = false,
  }) : monday = SemesterCalendar.mondayOf(semesterStart),
       generated = now.toLocal(),
       estimated = official == null {
    final stats = ScheduleStatistics(
      schedule: schedule,
      semesterStart: monday,
      now: generated,
      official: official,
    );
    final id = RegExp(r'^(\d{4})-(\d{4})-([12])$')
        .firstMatch(schedule.semester);
    term = id == null
        ? '学期回顾'
        : '${id[1]}–${id[2]} 学年 · 第${id[3] == '1' ? '一' : '二'}学期';
    start = stats.start;
    end = stats.end;
    total = stats.total;
    unknownToday = stats.unknownToday;
    busiestDate = stats.busiestDate;
    busiestCount = stats.busiestCount;
    weeks = [for (final w in stats.byWeek) w.sessions];
    peak = weeks.fold(0, math.max);
    final ranked = stats.subjects.entries.toList()
      ..sort((a, b) => b.value.sessions.compareTo(a.value.sessions));
    subjects = ranked.length;
    leaders = [
      for (final entry in ranked.take(3))
        (
          name: showCourseNames ? entry.key.$1 : null,
          sessions: entry.value.sessions,
        ),
    ];

    // ScheduleStatistics exposes early/evening counts for the current month
    // only. Use the same weekly expansion and partial final week for the term.
    final days = monday == start
        ? daysBetween(start, end) + 1
        : stats.teachingWeeks * 7;
    for (var w = 1; w <= weeks.length; w++) {
      final weekdays = <int>{};
      for (final lesson in weekLessons(schedule, w, recurringDays: days)) {
        if (lesson.course.flag == '停课') continue;
        weekdays.add(lesson.course.day);
        final minute = lesson.start;
        if (minute == null) {
          unknownStart++;
        } else if (minute < 9 * 60) {
          early++;
        } else if (minute >= 18 * 60) {
          evening++;
        }
      }
      classDays += weekdays.length;
    }
    assignments = tasks == null
        ? null
        : ReportTasks(tasks, schedule.semester, start, end, generated);
    power = history == null
        ? null
        : ReportPower(history, start, end, generated);
  }

  final DateTime monday, generated;
  final bool estimated;
  late final DateTime start, end;
  late final String term;
  late final CourseTotals total;
  late final int subjects, peak, busiestCount, unknownToday;
  late final DateTime? busiestDate;
  late final List<int> weeks;
  late final List<RankedCourse> leaders;
  late final ReportTasks? assignments;
  late final ReportPower? power;
  int classDays = 0, early = 0, evening = 0, unknownStart = 0;
  int get timed => total.sessions - total.unknownDuration;
}
