import '../models/course.dart';
import '../models/schedule_data.dart';

enum LessonStatus { unknown, upcoming, active, ended }

class AgendaLesson {
  AgendaLesson._(this.course, this._minute);

  final Course course;
  final int? _minute;
  static final _range = RegExp(
    r'^([01]?\d|2[0-3]):([0-5]\d)\s*-\s*([01]?\d|2[0-3]):([0-5]\d)$',
  );

  late final ({int start, int end})? time = _parse(course.timeRange);

  static ({int start, int end})? _parse(String text) {
    final match = _range.firstMatch(text.trim());
    if (match == null) return null;
    final start = int.parse(match[1]!) * 60 + int.parse(match[2]!);
    final end = int.parse(match[3]!) * 60 + int.parse(match[4]!);
    return start < end ? (start: start, end: end) : null;
  }

  LessonStatus get status {
    final range = time;
    if (range == null) return LessonStatus.unknown;
    if (_minute == null || _minute < range.start) return LessonStatus.upcoming;
    return _minute < range.end ? LessonStatus.active : LessonStatus.ended;
  }

  // A preview for tomorrow has no clock. Countdown values round up until
  // the exact minute boundary, so a running lesson never shows zero left.
  int? get minutesLeft {
    if (_minute == null) return null;
    return switch (status) {
      LessonStatus.upcoming => time!.start - _minute,
      LessonStatus.active => time!.end - _minute,
      _ => null,
    };
  }

  double? get progress => status == LessonStatus.active
      ? (_minute! - time!.start) / (time!.end - time!.start)
      : null;
}

class TodayAgenda {
  TodayAgenda._({
    required this.week,
    required this.beforeTerm,
    required this.today,
    required this.tomorrowWeek,
    required this.tomorrow,
    required this.nextClassDate,
  });

  final int? week;
  final bool beforeTerm;
  final List<AgendaLesson> today;
  final int? tomorrowWeek;
  final List<AgendaLesson> tomorrow;
  final DateTime? nextClassDate;

  bool get finished =>
      today.isNotEmpty &&
      today.every((lesson) => lesson.status == LessonStatus.ended);

  bool? get earlyTomorrow {
    if (tomorrow.any((lesson) => (lesson.time?.start ?? 1440) < 9 * 60)) {
      return true;
    }
    return tomorrow.any((lesson) => lesson.time == null) ? null : false;
  }

  // Overlapping classes can finish in a different order from their starts.
  AgendaLesson? get focus {
    AgendaLesson? active;
    AgendaLesson? upcoming;
    for (final lesson in today) {
      if (lesson.status == LessonStatus.active &&
          (active == null || lesson.time!.end < active.time!.end)) {
        active = lesson;
      } else if (lesson.status == LessonStatus.upcoming &&
          (upcoming == null || lesson.time!.start < upcoming.time!.start)) {
        upcoming = lesson;
      }
    }
    return active ?? upcoming;
  }

  factory TodayAgenda({
    required ScheduleData schedule,
    required DateTime semesterStart,
    required DateTime now,
  }) {
    // Count calendar days independently of local daylight saving changes.
    DateTime date(DateTime d) => DateTime.utc(d.year, d.month, d.day);
    final first = date(semesterStart)
        .subtract(Duration(days: semesterStart.weekday - 1));
    final offset = date(now).difference(first).inDays;
    final days = schedule.maxWeek * 7;
    int? weekAt(int day) => day >= 0 && day < days ? day ~/ 7 + 1 : null;
    final week = weekAt(offset);
    final tomorrowWeek = weekAt(offset + 1);

    List<AgendaLesson> lessons(int? week, int weekday, {int? minute}) {
      if (week == null) return const [];
      final list = schedule
          .coursesFor(week: week, day: weekday)
          .map((course) => AgendaLesson._(course, minute))
          .toList();
      list.sort((a, b) {
        final section = a.course.startSection.compareTo(b.course.startSection);
        if (section != 0) return section;
        return (a.time?.start ?? 1440).compareTo(b.time?.start ?? 1440);
      });
      return list;
    }

    // Search actual occurrences, including courses with unspecified weeks,
    // without repeating the first or last week outside the term.
    int? next;
    for (final course in schedule.courses) {
      if (course.day < 1 || course.day > 7) continue;
      final weekday = course.day - 1;
      if (course.weeks.isEmpty) {
        final day = offset < 0
            ? weekday
            : offset + 1 + (weekday - offset - 1) % 7;
        if (day < days && (next == null || day < next)) next = day;
      } else {
        for (final week in course.weeks) {
          final day = (week - 1) * 7 + weekday;
          if (week > 0 && day > offset && (next == null || day < next)) {
            next = day;
          }
        }
      }
    }
    return TodayAgenda._(
      week: week,
      beforeTerm: offset < 0,
      today: lessons(week, now.weekday, minute: now.hour * 60 + now.minute),
      tomorrowWeek: tomorrowWeek,
      tomorrow: lessons(tomorrowWeek, now.weekday % 7 + 1),
      nextClassDate: next == null
          ? null
          : DateTime(first.year, first.month, first.day + next),
    );
  }
}
