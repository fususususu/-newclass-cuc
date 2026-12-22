import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/models/course.dart';
import '../../core/models/schedule_data.dart';

import '../../core/schedule/schedule_change_marks.dart';
import '../../core/schedule/schedule_lessons.dart' show lessonTime;

// Light paper/ink, dark paper/ink, accent and picker label. The original
// light inks double as persisted IDs, including the yellow preset.
const courseSwatches = [
  (0xFFDCE9FF, 0xFF2548A0, 0xFF233762, 0xFFCEE0FF, 0xFF5B8DF3, '蓝色'),
  (0xFFD9F5EC, 0xFF125E4D, 0xFF173E37, 0xFFB0EDDA, 0xFF40B49A, '绿色'),
  (0xFFFFEAD1, 0xFF933E18, 0xFF513123, 0xFFFFD1AE, 0xFFEEA555, '橙色'),
  (0xFFEAE3FD, 0xFF594499, 0xFF3A2F58, 0xFFE0D1FF, 0xFF9D7AE5, '紫色'),
  (0xFFFFDDE3, 0xFF8F3553, 0xFF502C3E, 0xFFFFCADB, 0xFFED808F, '粉色'),
  (0xFFFAEDBC, 0xFF765414, 0xFF483E22, 0xFFFFE59F, 0xFFE6B53E, '黄色'),
  (0xFFD6F2FA, 0xFF135872, 0xFF143C4C, 0xFFBDEEFF, 0xFF4AAEC8, '青色'),
  (0xFFF8E2F6, 0xFF7F407B, 0xFF482942, 0xFFFBCFF7, 0xFFD37EC7, '紫红色'),
];

({Color paper, Color ink, Color accent}) _coursePalette(
  Course course,
  bool dark,
) {
  final custom = course.colorValue;
  final s = custom == null
      ? courseSwatches[course.name.hashCode % courseSwatches.length]
      : courseSwatches.where((s) => s.$2 == custom).firstOrNull;
  if (s != null) {
    return (
      paper: Color(dark ? s.$3 : s.$1),
      ink: Color(dark ? s.$4 : s.$2),
      accent: Color(s.$5),
    );
  }
  final tone = HSLColor.fromColor(Color(custom!))
      .withAlpha(1)
      .withSaturation(.62);
  return (
    paper: tone.withLightness(dark ? .21 : .92).toColor(),
    ink: tone.withLightness(dark ? .85 : .25).toColor(),
    accent: tone.withLightness(dark ? .68 : .55).toColor(),
  );
}

Color scheduleCourseAccent(Course course, {required bool dark}) =>
    _coursePalette(course, dark).accent;

/// 调停补课醒目配色：停=红、调=橙、补=绿，与普通课程色块明显区分。
({Color paper, Color ink, Color accent}) changeMarkColors(
  ChangeMarkKind kind, {
  required bool dark,
}) => switch (kind) {
  ChangeMarkKind.cancelled => (
    paper: Color(dark ? 0xFF4A1F24 : 0xFFFFD9DC),
    ink: Color(dark ? 0xFFFFB3BA : 0xFF8F1220),
    accent: const Color(0xFFE5484D),
  ),
  ChangeMarkKind.movedAway || ChangeMarkKind.movedIn => (
    paper: Color(dark ? 0xFF4A3418 : 0xFFFFE3B3),
    ink: Color(dark ? 0xFFFFCF8A : 0xFF8A4B00),
    accent: const Color(0xFFF08C00),
  ),
  ChangeMarkKind.makeup => (
    paper: Color(dark ? 0xFF173D2A : 0xFFC9F2D8),
    ink: Color(dark ? 0xFF8FE3B0 : 0xFF0B5C2E),
    accent: const Color(0xFF1FA855),
  ),
};

({Color paper, Color ink}) scheduleCourseColors(
  Course course, {
  required bool dark,
}) {
  final palette = _coursePalette(course, dark);
  return (paper: palette.paper, ink: palette.ink);
}

String? _breakBetween(ScheduleSlot before, ScheduleSlot after) {
  final a = lessonTime(before.timeRange), b = lessonTime(after.timeRange);
  if (a != null && b != null) {
    if (b.start - a.end < 30) return null;
    final middle = (a.end + b.start) ~/ 2;
    if (middle >= 11 * 60 + 30 && middle < 14 * 60) return '午休';
    if (middle >= 17 * 60 && middle < 19 * 60) return '晚休';
    return null;
  }
  return switch ((before.sections.lastOrNull, after.sections.firstOrNull)) {
    (4, 5) => '午休',
    (8, 9) => '晚休',
    _ => null,
  };
}

/// All coordinates are relative to the scrolling body, excluding its header.
/// Keep the school's rows intact so drag offsets within grouped slots survive.
class ScheduleRows {
  ScheduleRows(
    List<ScheduleSlot> slots, {
    required double viewport,
    required double scale,
    required Iterable<PlacedCourse> courses,
    required int Function(Course) detailCount,
  }) : breakHeight = 28 * scale {
    final heights = [
      for (final slot in slots)
        (slot.sections.length > 1 ? 86.0 : 54.0) * scale,
    ];
    for (var i = 1; i < slots.length; i++) {
      final label = _breakBetween(slots[i - 1], slots[i]);
      if (label != null && !breaks.containsValue(label)) breaks[i] = label;
    }
    for (final item in courses) {
      // A meeting spanning a boundary occupies that time. Never cover a
      // course with a rest label or make part of its card undroppable.
      breaks.removeWhere((i, _) => item.start < i && i <= item.end);
      final minimum = (62 + 16 * detailCount(item.course)) * scale;
      final count = item.end - item.start + 1;
      for (var i = item.start; i <= item.end; i++) {
        heights[i] = math.max(heights[i], minimum / count);
      }
    }
    final available = viewport - breaks.length * breakHeight;
    final natural = heights.fold(0.0, (a, b) => a + b);
    final stretch = natural == 0 ? 1.0 : (available / natural).clamp(1.0, 2.0);
    for (var i = 0; i < slots.length; i++) {
      if (breaks.containsKey(i)) height += breakHeight;
      tops.add(height);
      height += heights[i] * stretch;
      bottoms.add(height);
    }
  }

  final double breakHeight;
  final breaks = <int, String>{};
  final tops = <double>[];
  final bottoms = <double>[];
  double height = 0;

  int? rowAt(double y) {
    final i = bottoms.indexWhere((bottom) => y < bottom);
    return i >= 0 && y >= tops[i] ? i : null;
  }
}

/// Keep the length and gaps of the original meeting. Never silently shorten
/// a multi-period course when the target is near the bottom of the grid.
Course? dragScheduleCourse(
  Course course, {
  required int week,
  required int day,
  required int row,
  required List<ScheduleSlot> slots,
}) {
  if (row < 0 ||
      row >= slots.length ||
      slots[row].sections.isEmpty ||
      course.sections.isEmpty ||
      day < 1 ||
      day > 7 ||
      week < 1) {
    return null;
  }
  final source = _slotIndexFor(course.startSection, slots);
  final offset = slots[source].sections.indexOf(course.startSection);
  final target = slots[row].sections;
  final delta =
      target[offset.clamp(0, target.length - 1)] - course.startSection;
  final sections = [for (final section in course.sections) section + delta];
  final valid = slots.expand((s) => s.sections).toSet();
  if (!sections.every(valid.contains)) return null;
  final moved = course.copyWith(day: day, weeks: [week], sections: sections);
  return moved.copyWith(
    timeLabel: moved.periodLabel,
    timeRange: delta == 0
        ? course.timeRange
        : ScheduleSlot.rangeFor(slots, sections),
  );
}

class _CourseEntry {
  const _CourseEntry(this.course, this.start, this.end);

  final Course course;
  final int start;
  final int end;
}

class PlacedCourse {
  const PlacedCourse({
    required this.day,
    required this.course,
    required this.start,
    required this.end,
    required this.column,
    required this.columns,
  });

  final int day;
  final Course course;
  final int start;
  final int end;
  final int column;
  final int columns;
}

List<PlacedCourse> layoutScheduleDay(
  int day,
  List<Course> courses,
  List<ScheduleSlot> slots,
) {
  if (courses.isEmpty) return const [];
  final entries =
      courses
          .map(
            (course) => _CourseEntry(
              course,
              _slotIndexFor(course.startSection, slots),
              _slotIndexFor(course.endSection, slots),
            ),
          )
          .toList()
        ..sort((a, b) {
          final start = a.start.compareTo(b.start);
          return start != 0 ? start : a.end.compareTo(b.end);
        });

  final result = <PlacedCourse>[];
  var cluster = <_CourseEntry>[];
  var clusterEnd = -1;

  void flush() {
    if (cluster.isEmpty) return;
    final columnEnds = <int>[];
    final columns = <int>[];
    for (final entry in cluster) {
      var column = 0;
      while (column < columnEnds.length && columnEnds[column] >= entry.start) {
        column++;
      }
      if (column == columnEnds.length) {
        columnEnds.add(entry.end);
      } else {
        columnEnds[column] = entry.end;
      }
      columns.add(column);
    }
    final columnCount = math.max(1, columnEnds.length);
    for (var index = 0; index < cluster.length; index++) {
      result.add(
        PlacedCourse(
          day: day,
          course: cluster[index].course,
          start: cluster[index].start,
          end: cluster[index].end,
          column: columns[index],
          columns: columnCount,
        ),
      );
    }
    cluster = <_CourseEntry>[];
  }

  for (final entry in entries) {
    if (cluster.isEmpty || entry.start <= clusterEnd) {
      cluster.add(entry);
      clusterEnd = math.max(clusterEnd, entry.end);
    } else {
      flush();
      clusterEnd = entry.end;
      cluster.add(entry);
    }
  }
  flush();
  return result;
}

int _slotIndexFor(int section, List<ScheduleSlot> slots) {
  for (var index = 0; index < slots.length; index++) {
    if (slots[index].sections.contains(section)) return index;
  }
  if (slots.isEmpty) return 0;
  final fallback = section <= 0 ? 0 : ((section - 1) / 2).floor();
  return fallback.clamp(0, slots.length - 1);
}
