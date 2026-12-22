import 'dart:math' as math;

import '../models/course.dart';
import '../models/schedule_data.dart';

/// A single meeting, after expanding weeks and joining consecutive sections.
/// The clock span can include breaks. Only known teaching intervals contribute
/// to [minutes], so a missing time never becomes an assumed 45-minute class.
typedef Lesson = ({Course course, int? start, int? end, int? minutes});
typedef LessonTime = ({int start, int end});

final _clock = RegExp(
  r'^([01]?\d|2[0-3]):([0-5]\d)\s*-\s*([01]?\d|2[0-3]):([0-5]\d)$',
);

LessonTime? lessonTime(String value) {
  final m = _clock.firstMatch(value.trim());
  if (m == null) return null;
  int minute(int i) => int.parse(m[i]!) * 60 + int.parse(m[i + 1]!);
  final start = minute(1), end = minute(3);
  return start < end ? (start: start, end: end) : null;
}

String _clockText(int minute) =>
    '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}';

final _whitespace = RegExp(r'\s+');

String _clean(String text) => text.trim().replaceAll(_whitespace, ' ');

// The portal also uses P for ordinary rescheduling. Never infer cancellation
// from that flag, a missing row, the timetable notes or a local annotation.
final _cancelled = RegExp(r'[（(【\[]\s*停课\s*[）)】\]]|^停课[：: ]+|\s+停课$');

bool lessonCancelled(Course c) =>
    c.flag.trim().startsWith('停') ||
    _cancelled.hasMatch(c.name) ||
    c.room.trim() == '停课' ||
    _cancelled.hasMatch(c.rawWeeks);

List<Lesson> weekLessons(ScheduleData data, int week, {int? recurringDays}) {
  final groups = <(String, String, String, int, String), List<Course>>{};
  for (final c in data.coursesFor(week: week)) {
    if (c.day < 1 || c.day > 7) continue;
    if (c.weeks.isEmpty &&
        recurringDays != null &&
        (week - 1) * 7 + c.day > recurringDays) {
      continue;
    }
    final name = _clean(c.name.replaceAll(_cancelled, ''));
    if (name.isEmpty) continue;
    final cancelled = lessonCancelled(c);
    final key = (
      name,
      _clean(c.teacher),
      _clean(c.room),
      c.day,
      cancelled ? '停课' : '',
    );
    final sections = c.sections.where((s) => s > 0).toSet().toList()..sort();
    if (sections.isEmpty) continue;
    final entries = groups[key] ??= [];
    var first = 0;
    for (var i = 1; i <= sections.length; i++) {
      if (i < sections.length && sections[i] == sections[i - 1] + 1) continue;
      final run = sections.sublist(first, i);
      entries.add(
        Course(
          name: name,
          teacher: key.$2,
          room: key.$3,
          day: c.day,
          flag: key.$5,
          sections: run,
          weeks: [week],
          timeRange: run.length == sections.length ? c.timeRange : '',
        ),
      );
      first = i;
    }
  }
  final result = <Lesson>[];
  for (final entries in groups.values) {
    entries.sort((a, b) => a.startSection.compareTo(b.startSection));
    var first = 0, last = entries.first.endSection;
    for (var i = 1; i <= entries.length; i++) {
      if (i < entries.length && entries[i].startSection <= last + 1) {
        last = math.max(last, entries[i].endSection);
        continue;
      }
      result.add(_join(entries.sublist(first, i), data.slots, last));
      if (i < entries.length) {
        first = i;
        last = entries[i].endSection;
      }
    }
  }
  return result;
}

Lesson _join(List<Course> entries, List<ScheduleSlot> slots, int last) {
  final first = entries.first;
  final times = <LessonTime>{};
  final timed = <int>{};
  final sections = [for (var s = first.startSection; s <= last; s++) s];
  for (final c in entries) {
    final given = lessonTime(c.timeRange);
    final covered = slots
        .where((slot) => slot.sections.any(c.sections.contains))
        .toList();
    // A multi-slot row often carries just the first slot's time in the HTML.
    // A missing later slot must not turn the first bell into the final bell.
    final firstSlot = covered.isEmpty
        ? null
        : lessonTime(covered.first.timeRange);
    final lastSlot = covered.isEmpty
        ? null
        : lessonTime(covered.last.timeRange);
    if (given != null &&
        given != firstSlot &&
        given != (start: firstSlot?.start, end: lastSlot?.end)) {
      times.add(given);
      timed.addAll(c.sections);
      continue;
    }
    for (final slot in covered) {
      final interval = lessonTime(slot.timeRange);
      if (interval == null) continue;
      times.add(interval);
      timed.addAll(slot.sections.where(c.sections.contains));
    }
  }
  final ordered = times.toList()..sort((a, b) => a.start.compareTo(b.start));
  var minutes = 0, finish = 0;
  for (final interval in ordered) {
    minutes += math.max(0, interval.end - math.max(finish, interval.start));
    finish = math.max(finish, interval.end);
  }
  final start = timed.contains(sections.first) ? ordered.first.start : null;
  final end = timed.contains(last) ? finish : null;
  final range = start == null || end == null
      ? ''
      : '${_clockText(start)}-${_clockText(end)}';
  return (
    course: first.copyWith(sections: sections, timeRange: range),
    start: start,
    end: end,
    minutes: timed.length == sections.length ? minutes : null,
  );
}
