import 'dart:math' as math;

import '../models/schedule_data.dart';
import 'schedule_lessons.dart';
import 'today_agenda.dart';

typedef SchoolTerm = ({DateTime start, DateTime end, int weeks});

/// Counts finished meetings, not attendance. An ongoing class is still part
/// of the remaining workload until the end of its last section.
class CourseTotals {
  int sessions = 0, finished = 0;
  int sections = 0, finishedSections = 0;
  int minutes = 0, finishedMinutes = 0, unknownDuration = 0;

  int get remaining => sessions - finished;
  int get remainingSections => sections - finishedSections;

  void _add(Lesson lesson, bool ended) {
    sessions++;
    sections += lesson.course.sections.length;
    if (lesson.minutes == null) unknownDuration++;
    minutes += lesson.minutes ?? 0;
    if (ended) {
      finished++;
      finishedSections += lesson.course.sections.length;
      finishedMinutes += lesson.minutes ?? 0;
    }
  }
}

DateTime _day(DateTime d, [int offset = 0]) =>
    DateTime(d.year, d.month, d.day + offset);

int _days(DateTime a, DateTime b) => DateTime.utc(
  a.year,
  a.month,
  a.day,
).difference(DateTime.utc(b.year, b.month, b.day)).inDays;

class ScheduleStatistics {
  ScheduleStatistics({
    required ScheduleData schedule,
    required DateTime semesterStart,
    required DateTime now,
    SchoolTerm? official,
  }) : today = _day(now),
       estimated = official == null {
    final weeks = official?.weeks ?? schedule.maxWeek;
    final monday = SemesterCalendar.mondayOf(semesterStart);
    start = _day(official?.start ?? monday);
    end = _day(official?.end ?? _day(monday, weeks * 7 - 1));
    final span = math.max(1, _days(end, start) + 1);
    elapsedDays = _days(today, start).clamp(0, span);
    progress = elapsedDays / span;
    // Keep the user's week-one Monday for course dates. The school calendar
    // supplies term boundaries without silently changing a saved timetable.
    final count = schedule.courses.expand((c) => c.weeks).fold(weeks, math.max);
    final recurringDays = monday == start ? span : weeks * 7;
    byWeek = List.generate(count, (_) => CourseTotals());
    final lessons = [
      for (var w = 1; w <= count; w++)
        ...weekLessons(
          schedule,
          w,
          recurringDays: recurringDays,
        ).where((l) => !l.course.flag.startsWith('停')),
    ];
    final agenda = TodayAgenda(
      schedule: ScheduleData(
        semester: schedule.semester,
        timeModeId: schedule.timeModeId,
        weekdays: schedule.weekdays,
        slots: schedule.slots,
        courses: [for (final l in lessons) l.course],
        notes: const [],
        fetchedAt: schedule.fetchedAt,
        weekCount: count,
      ),
      semesterStart: monday,
      now: now,
    );
    currentWeek = today.isBefore(start) || today.isAfter(end)
        ? null
        : SemesterCalendar.weekForDate(today, start);
    timetableWeek = agenda.week;
    teachingWeeks = weeks;
    final statuses = {for (final l in agenda.today) l.course: l.status};
    final daily = <DateTime, int>{};
    for (final lesson in lessons) {
      final c = lesson.course;
      final week = c.weeks.single;
      final day = _day(monday, (week - 1) * 7 + c.day - 1);
      final ended = day.isBefore(today) || statuses[c] == LessonStatus.ended;
      if (day == today && statuses[c] == LessonStatus.unknown) unknownToday++;
      total._add(lesson, ended);
      byWeek[week - 1]._add(lesson, ended);
      (subjects[(c.name, c.teacher)] ??= CourseTotals())._add(lesson, ended);
      if (lastDate == null || day.isAfter(lastDate!)) lastDate = day;
      daily[day] = (daily[day] ?? 0) + 1;
      if (day.year == today.year && day.month == today.month) {
        final minute = lesson.start;
        if (minute == null) {
          monthUnknown++;
        } else if (minute < 9 * 60) {
          early++;
        } else if (minute >= 18 * 60) {
          evening++;
        }
      }
    }
    for (final entry in daily.entries) {
      if (entry.value > busiestCount ||
          (entry.value == busiestCount && entry.key.isBefore(busiestDate!))) {
        busiestDate = entry.key;
        busiestCount = entry.value;
      }
    }
    var free = 0;
    for (var i = 0; i < span; i++) {
      final date = _day(start, i);
      free = daily.containsKey(date) ? 0 : free + 1;
      if (free > longestBreak) {
        longestBreak = free;
        breakStart = _day(date, 1 - free);
        breakEnd = date;
      }
    }
  }

  final DateTime today;
  final bool estimated;
  late final DateTime start, end;
  late final int elapsedDays, teachingWeeks;
  late final double progress;
  late final int? currentWeek, timetableWeek;
  final total = CourseTotals();
  final subjects = <(String, String), CourseTotals>{};
  late final List<CourseTotals> byWeek;
  int early = 0, evening = 0, monthUnknown = 0, unknownToday = 0;
  DateTime? busiestDate, lastDate, breakStart, breakEnd;
  int busiestCount = 0, longestBreak = 0;

  CourseTotals get thisWeek =>
      timetableWeek == null ? CourseTotals() : byWeek[timetableWeek! - 1];
  int get untilEnd => _days(end, today);
  int? get untilLast => lastDate == null ? null : _days(lastDate!, today);
}
