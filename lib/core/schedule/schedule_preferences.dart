import '../models/course.dart';
import '../models/schedule_data.dart';
import 'schedule_lessons.dart';

enum BellMode {
  school('跟随教务'),
  winter('冬季'),
  summer('夏季'),
  custom('自定义');

  const BellMode(this.label);
  final String label;
}

/// Key by section numbers, never row position. A different timetable may
/// contain extra evening classes or use a different grouping of sections.
class SchedulePreferences {
  const SchedulePreferences({
    this.mode = BellMode.school,
    this.profiles = const {},
    this.weekends = true,
    this.room = true,
    this.teacher = false,
    this.note = true,
    this.opacity = 1,
  });

  final BellMode mode;
  final Map<BellMode, Map<String, String>> profiles;
  final bool weekends, room, teacher, note;
  final double opacity;

  // Editable examples only. Never activate a template without confirmation.
  static String example(BellMode mode, ScheduleSlot slot) {
    final summer = mode == BellMode.summer;
    if (!summer && mode != BellMode.winter) return slot.timeRange;
    return switch (slot.sections.join(',')) {
      '1,2' => '08:00-09:40',
      '3,4' => '10:00-11:40',
      '5,6' => summer ? '14:30-16:10' : '14:00-15:40',
      '7,8' => summer ? '16:30-18:10' : '16:00-17:40',
      '9,10' => summer ? '19:00-20:40' : '18:30-20:10',
      _ => slot.timeRange,
    };
  }

  Map<String, dynamic> toJson() => {
    'mode': mode.name,
    'profiles': {for (final e in profiles.entries) e.key.name: e.value},
    'weekends': weekends,
    'room': room,
    'teacher': teacher,
    'note': note,
    'opacity': opacity,
  };

  factory SchedulePreferences.fromJson(Map<String, dynamic> json) {
    final profiles = <BellMode, Map<String, String>>{};
    final raw = json['profiles'] as Map? ?? const {};
    for (final mode in BellMode.values.skip(1)) {
      if (raw[mode.name] case final Map values) {
        final times = Map<String, String>.from(values);
        if (times.values.any((s) => lessonTime(s) == null)) {
          throw const FormatException('作息时间无效');
        }
        profiles[mode] = times;
      }
    }
    return SchedulePreferences(
      mode: BellMode.values.byName(json['mode'] as String? ?? 'school'),
      profiles: profiles,
      weekends: json['weekends'] as bool? ?? true,
      room: json['room'] as bool? ?? true,
      teacher: json['teacher'] as bool? ?? false,
      note: json['note'] as bool? ?? true,
      opacity: (json['opacity'] as num? ?? 1).toDouble().clamp(.2, 1.0),
    );
  }

  static List<ScheduleSlot> baseSlots(ScheduleData? raw) =>
      raw == null || raw.slots.isEmpty ? ScheduleSlot.fallback : raw.slots;

  static bool ordered(Iterable<String> times) {
    var end = 0;
    for (final value in times) {
      final time = lessonTime(value);
      if (time == null || time.start < end) return false;
      end = time.end;
    }
    return true;
  }

  List<ScheduleSlot> slotsFor(ScheduleData? raw) {
    final base = baseSlots(raw);
    final times = profiles[mode];
    if (mode == BellMode.school || times == null) return base;
    final slots = [
      for (final s in base)
        ScheduleSlot(
          label: s.label,
          sections: s.sections,
          timeRange: times[s.sections.join(',')] ?? s.timeRange,
        ),
    ];
    return ordered(slots.map((s) => s.timeRange)) ? slots : base;
  }

  /// Individual clock overrides take priority over the bell schedule. Derive
  /// times from the original snapshot each time, never from a previous profile.
  Course effectiveCourse(Course c, ScheduleData? raw) {
    if (mode == BellMode.school) return c;
    final base = ScheduleSlot.rangeFor(baseSlots(raw), c.sections);
    if (c.timeRange.isNotEmpty && c.timeRange != base) return c;
    final time = ScheduleSlot.rangeFor(slotsFor(raw), c.sections);
    return time.isEmpty ? c : c.copyWith(timeRange: time);
  }

  ScheduleData apply(ScheduleData merged) {
    if (mode == BellMode.school) return merged;
    return ScheduleData(
      semester: merged.semester,
      timeModeId: merged.timeModeId,
      weekdays: merged.weekdays,
      slots: slotsFor(merged),
      courses: [for (final c in merged.courses) effectiveCourse(c, merged)],
      notes: merged.notes,
      fetchedAt: merged.fetchedAt,
      currentWeekHint: merged.currentWeekHint,
      weekCount: merged.weekCount,
    );
  }
}
