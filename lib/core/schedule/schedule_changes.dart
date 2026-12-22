import 'dart:math' as math;

import '../models/course.dart';
import '../models/schedule_data.dart';
import 'schedule_lessons.dart';

enum ScheduleChangeKind { moved, room, added, removed, cancelled }

class ScheduleChange {
  const ScheduleChange({this.before, this.after});
  final Course? before;
  final Course? after;

  ScheduleChangeKind get kind {
    final a = before, b = after;
    if (b == null) return ScheduleChangeKind.removed;
    if (b.flag.startsWith('停')) return ScheduleChangeKind.cancelled;
    if (a == null || a.flag.startsWith('停')) return ScheduleChangeKind.added;
    if (_slot(a) == _slot(b) &&
        a.weeks.first == b.weeks.first &&
        a.room != b.room) {
      return ScheduleChangeKind.room;
    }
    return ScheduleChangeKind.moved;
  }

  Map<String, dynamic> toJson() => {
    if (before != null) 'before': before!.toJson(),
    if (after != null) 'after': after!.toJson(),
  };

  factory ScheduleChange.fromJson(Map<String, dynamic> json) {
    Course? read(String key) {
      if (json[key] == null) return null;
      final c = Course.fromJson(json[key] as Map<String, dynamic>);
      if (c.day < 1 ||
          c.day > 7 ||
          c.weeks.isEmpty ||
          c.sections.isEmpty ||
          c.name.isEmpty) {
        throw const FormatException('无效的课表变动');
      }
      return c;
    }

    final change = ScheduleChange(before: read('before'), after: read('after'));
    if (change.before == null && change.after == null) {
      throw const FormatException('空的课表变动');
    }
    return change;
  }
}

class ScheduleChangeBatch {
  const ScheduleChangeBatch(this.fetchedAt, this.changes);
  final DateTime fetchedAt;
  final List<ScheduleChange> changes;
  static const historyLimit = 30;

  Map<String, dynamic> toJson() => {
    'fetchedAt': fetchedAt.toIso8601String(),
    'changes': changes.map((e) => e.toJson()).toList(),
  };

  factory ScheduleChangeBatch.fromJson(Map<String, dynamic> json) =>
      ScheduleChangeBatch(
        DateTime.parse(json['fetchedAt'] as String),
        (json['changes'] as List)
            .map(
              (item) => ScheduleChange.fromJson(item as Map<String, dynamic>),
            )
            .toList(),
      );
}

(int, int, int, String) _slot(Course c) =>
    (c.day, c.startSection, c.endSection, c.timeRange);

Object? _pattern(Course? c) =>
    c == null ? null : (c.name, c.teacher, c.room, c.flag, _slot(c));

// A course has no stable portal ID. A mutual, unique best match is required.
// Never resolve a tie by row order, distance in days or the first free row.
int _score(Course a, Course b) {
  if (a.name != b.name || a.teacher != b.teacher) return 0;
  final sameWeek = a.weeks.single == b.weeks.single;
  final sameSlot = _slot(a) == _slot(b);
  final sameRoom = a.room.isNotEmpty && a.room == b.room;
  if (!sameSlot && !sameRoom && a.teacher.isEmpty) return 0;
  return (sameWeek ? 8 : 0) + (sameSlot ? 4 : 0) + (sameRoom ? 2 : 0) + 1;
}

Course? _unique(Course source, Iterable<Course> choices) {
  var best = 0;
  Course? match;
  for (final candidate in choices) {
    final score = _score(source, candidate);
    if (score > best) {
      best = score;
      match = candidate;
    } else if (score == best) {
      match = null;
    }
  }
  return match;
}

/// A room change halfway through a block must leave its unchanged half out
/// of the report. Don't trim two overlapping, shifted blocks (1–2 → 2–3).
Iterable<Course> _unmatched(
  List<Course> source,
  List<Course> other,
  List<ScheduleSlot> slots,
) sync* {
  for (final c in source) {
    final remaining = c.sections.toSet();
    for (final d in other) {
      if (_pattern(c) == _pattern(d)) {
        remaining.clear();
        break;
      }
      if (c.day != d.day ||
          c.name != d.name ||
          c.teacher != d.teacher ||
          c.room != d.room ||
          c.flag != d.flag ||
          c.sections.length == d.sections.length) {
        continue;
      }
      if (c.sections.every(d.sections.contains) ||
          d.sections.every(c.sections.contains)) {
        remaining.removeAll(d.sections);
      }
    }
    if (remaining.length == c.sections.length) {
      yield c;
    } else {
      var run = <int>[];
      for (final s in remaining) {
        run.add(s);
        if (!remaining.contains(s + 1)) {
          yield c.copyWith(
            sections: run,
            timeRange: ScheduleSlot.rangeFor(slots, run),
          );
          run = [];
        }
      }
    }
  }
}

List<ScheduleChange> scheduleChanges(
  ScheduleData? previous,
  ScheduleData next,
) {
  if (previous == null ||
      next.semester.trim().isEmpty ||
      previous.semester != next.semester) {
    return const [];
  }
  final old = <Course>[], fresh = <Course>[];
  // Use a common horizon so adding a late class doesn't also "extend" every
  // recurring course without explicit weeks.
  final weeks = math.max(previous.maxWeek, next.maxWeek);
  for (var week = 1; week <= weeks; week++) {
    final a = weekLessons(previous, week).map((e) => e.course).toList();
    final b = weekLessons(next, week).map((e) => e.course).toList();
    old.addAll(_unmatched(a, b, previous.slots));
    fresh.addAll(_unmatched(b, a, next.slots));
  }

  final pairs = <(Object?, Object?, int), List<ScheduleChange>>{};
  void record(Course? a, Course? b) {
    final shift = a == null || b == null ? 0 : b.weeks.single - a.weeks.single;
    final key = (_pattern(a), _pattern(b), shift);
    (pairs[key] ??= []).add(ScheduleChange(before: a, after: b));
  }

  // Resolve mutual matches together. Removing a strong match can leave a
  // second, previously tied move with only one eligible destination.
  final matched = <Course, Course>{};
  final remaining = old.toSet();
  final available = fresh.toSet();
  while (remaining.isNotEmpty && available.isNotEmpty) {
    final round = <Course, Course>{};
    for (final a in remaining) {
      final b = _unique(a, available);
      if (b != null && _unique(b, remaining) == a) round[a] = b;
    }
    if (round.isEmpty) break;
    matched.addAll(round);
    remaining.removeAll(round.keys);
    available.removeAll(round.values);
  }
  for (final a in old) {
    if (matched.containsKey(a) || !a.flag.startsWith('停')) {
      record(a, matched[a]);
    }
  }
  for (final b in available) {
    record(null, b);
  }

  return [
    for (final group in pairs.values)
      ScheduleChange(
        before: group.first.before?.copyWith(
          weeks: [for (final c in group) c.before!.weeks.single],
        ),
        after: group.first.after?.copyWith(
          weeks: [for (final c in group) c.after!.weeks.single],
        ),
      ),
  ];
}
