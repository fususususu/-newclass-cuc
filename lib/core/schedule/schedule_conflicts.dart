import '../models/course.dart';
import '../models/schedule_data.dart';
import 'schedule_lessons.dart';

bool scheduleCoursesOverlap(Course a, Course b) {
  if (a.day != b.day) return false;
  if (a.sections.any(b.sections.contains)) return true;
  final first = lessonTime(a.timeRange), second = lessonTime(b.timeRange);
  return first != null &&
      second != null &&
      first.start < second.end &&
      second.start < first.end;
}

/// Compare occurrences after applying all edits. A move into another week
/// can collide even with a second meeting of the same series.
List<String> newScheduleConflicts(ScheduleData? before, ScheduleData after) {
  // A makeup and its source can occur in the same week, even on multiple days.
  (String, int?, int, DateTime?) occurrence(Course c, int week) => (
    c.editId,
    c.movedFromWeek ?? (c.makeupFrom == null ? week : null),
    c.day,
    c.makeupFrom,
  );
  final result = <(String, String, int), List<int>>{};
  for (var week = 1; week <= after.maxWeek; week++) {
    final old = {
      for (final c in before?.coursesFor(week: week) ?? const <Course>[])
        if (!lessonCancelled(c)) occurrence(c, week): c,
    };
    final courses = after
        .coursesFor(week: week)
        .where((c) => !lessonCancelled(c))
        .toList();
    for (var i = 0; i < courses.length; i++) {
      final a = courses[i];
      for (var j = i + 1; j < courses.length; j++) {
        final b = courses[j];
        if (!scheduleCoursesOverlap(a, b)) continue;
        final x = old[occurrence(a, week)];
        final y = old[occurrence(b, week)];
        if (x != null &&
            y != null &&
            scheduleCoursesOverlap(x, y) &&
            x.day == a.day &&
            x.sections.join(',') == a.sections.join(',') &&
            y.sections.join(',') == b.sections.join(',') &&
            x.timeRange == a.timeRange &&
            y.timeRange == b.timeRange) {
          continue;
        }
        (result[(
                  '${a.name} ${a.periodLabel}',
                  '${b.name} ${b.periodLabel}',
                  a.day,
                )] ??=
                [])
            .add(week);
      }
    }
  }
  return [
    for (final e in result.entries)
      '第 ${e.value.toSet().join('、')} 周 · ${ScheduleData.weekdayNames[e.key.$3 - 1]}\n${e.key.$1} 与 ${e.key.$2}',
  ];
}
