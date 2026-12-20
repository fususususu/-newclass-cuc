import '../models/schedule_data.dart';
import 'schedule_changes.dart';
import 'schedule_edits.dart';
import 'schedule_preferences.dart';

/// A read-only snapshot. Opening one never replaces the live timetable.
class ScheduleArchive {
  ScheduleArchive({
    required this.original,
    required this.semesterStart,
    required this.edits,
    required this.changes,
    required this.preferences,
  });

  final ScheduleData original;
  final DateTime semesterStart;
  final ScheduleEdits edits;
  final List<ScheduleChangeBatch> changes;
  final SchedulePreferences preferences;
  String get semester => original.semester;
  late final ScheduleData schedule = preferences.apply(
    edits.apply(original, semesterStart: semesterStart),
  );

  Map<String, dynamic> toJson() => {
    'original': original.toJson(),
    'semesterStart': semesterStart.toIso8601String(),
    'edits': edits.toJson(),
    'changes': [for (final batch in changes) batch.toJson()],
    'preferences': preferences.toJson(),
  };

  factory ScheduleArchive.fromJson(Map<String, dynamic> json) {
    final original = ScheduleData.fromJson(
      json['original'] as Map<String, dynamic>,
    );
    final edits = ScheduleEdits.fromJson(json['edits'] as Map<String, dynamic>);
    final start = DateTime.parse(json['semesterStart'] as String);
    if (original.semester.isEmpty ||
        start.weekday != DateTime.monday ||
        [
          ...original.courses,
          ...edits.added.values,
        ].any((c) => c.day < 1 || c.day > 7)) {
      throw const FormatException('学期存档无效');
    }
    return ScheduleArchive(
      original: original,
      semesterStart: start,
      edits: edits,
      changes: [
        for (final item in (json['changes'] as List).take(
          ScheduleChangeBatch.historyLimit,
        ))
          ScheduleChangeBatch.fromJson(item as Map<String, dynamic>),
      ],
      preferences: SchedulePreferences.fromJson(
        json['preferences'] as Map<String, dynamic>,
      ),
    );
  }
}
