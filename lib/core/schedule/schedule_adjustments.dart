import '../models/course.dart';
import '../models/schedule_data.dart';
import 'schedule_lessons.dart';

DateTime _date(DateTime value) => DateTime(value.year, value.month, value.day);
String _key(DateTime value) => value.toIso8601String().split('T').first;

DateTime? _parse(Object? value) {
  if (value is! String || value.length != 10) return null;
  final date = DateTime.tryParse(value);
  return date != null && _key(date) == value ? date : null;
}

/// A null source cancels the target day. Dates stay fixed if week one changes.
class ScheduleAdjustment {
  ScheduleAdjustment(DateTime target, {DateTime? source})
    : target = _date(target),
      source = source == null ? null : _date(source) {
    if (this.target == this.source) throw ArgumentError('补课日期不能与来源日期相同');
  }

  final DateTime target;
  final DateTime? source;

  bool inTerm(DateTime semesterStart, int weeks) {
    final start = SemesterCalendar.mondayOf(semesterStart);
    final end = DateTime(start.year, start.month, start.day + weeks * 7);
    bool valid(DateTime d) => !d.isBefore(start) && d.isBefore(end);
    return valid(target) && (source == null || valid(source!));
  }

  Map<String, dynamic> toJson() => {
    'target': _key(target),
    'source': source == null ? null : _key(source!),
  };

  static Map<DateTime, ScheduleAdjustment> decode(Object? values) {
    final result = <DateTime, ScheduleAdjustment>{};
    if (values is List) {
      for (final item in values) {
        // A missing or corrupt source must never turn a makeup into a day off.
        if (item is! Map || !item.containsKey('source')) continue;
        final target = _parse(item['target']);
        final source = _parse(item['source']);
        if (target == null || source == target) continue;
        if (item['source'] != null && source == null) continue;
        result[target] = ScheduleAdjustment(target, source: source);
      }
    }
    return Map.unmodifiable(result);
  }
}

/// Read every source from the same edited timetable. Cancelling a holiday and
/// teaching its classes on Saturday must work in either order, even for swaps.
ScheduleData adjustSchedule(
  ScheduleData base,
  DateTime start,
  Iterable<ScheduleAdjustment> rules,
) {
  final weeks = base.maxWeek;
  final removed = <int, Set<int>>{};
  final copies = <Course>[];
  for (final rule in rules) {
    if (!rule.inTerm(start, weeks)) continue;
    final day = rule.target.weekday;
    final week = SemesterCalendar.weekForDate(rule.target, start);
    (removed[day] ??= {}).add(week);
    final source = rule.source;
    if (source == null) continue;
    for (final c in base.coursesFor(
      week: SemesterCalendar.weekForDate(source, start),
      day: source.weekday,
    )) {
      if (lessonCancelled(c)) continue;
      copies.add(
        c.copyWith(day: day, weeks: [week], flag: 'P', makeupFrom: source),
      );
    }
  }
  if (removed.isEmpty) return base;
  final courses = <Course>[];
  for (final c in base.courses) {
    final excluded = removed[c.day];
    if (excluded == null ||
        (c.weeks.isNotEmpty && !c.weeks.any(excluded.contains))) {
      courses.add(c);
      continue;
    }
    final original = c.weeks.isEmpty
        ? List.generate(weeks, (i) => i + 1)
        : c.weeks;
    final remaining = original.where((w) => !excluded.contains(w)).toList();
    // Empty weeks means every week. Never revive a removed final occurrence.
    if (remaining.isNotEmpty) {
      courses.add(
        c.copyWith(weeks: remaining, flag: lessonCancelled(c) ? '停课' : null),
      );
    }
  }
  return ScheduleData(
    semester: base.semester,
    timeModeId: base.timeModeId,
    weekdays: base.weekdays,
    slots: base.slots,
    courses: [...courses, ...copies],
    notes: base.notes,
    fetchedAt: base.fetchedAt,
    currentWeekHint: base.currentWeekHint,
    weekCount: weeks,
  );
}
