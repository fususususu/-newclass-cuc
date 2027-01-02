import 'dart:convert';

import '../../core/models/course.dart';
import '../../core/models/schedule_data.dart';
import '../../core/schedule/schedule_edits.dart';
import '../../core/schedule/web_rows.dart';
import '../../core/storage/settings_store.dart';
import 'sync_transport.dart';

Document timetableDocument(SettingsStore store) {
  final schedule = store.schedule!;
  final start =
      store.semesterStart ?? SemesterCalendar.defaultStart(schedule.semester);
  return {
    'term': schedule.semester,
    'start': start.toIso8601String().substring(0, 10),
    'rows': webRows(schedule, start),
  };
}

String _identity(Map row) =>
    jsonEncode([row['name'], row['room'], row['date'], row['time']]);
List<int> _sections(Map row, ScheduleData data) {
  final period = RegExp(r'第(\d+)(?:-(\d+))?节')
      .firstMatch(row['period'] as String);
  if (period != null) {
    final a = int.parse(period[1]!), b = int.parse(period[2] ?? period[1]!);
    if (a > 0 && b >= a && b <= 30) return [for (int i = a; i <= b; i++) i];
  }
  int minute(String s) {
    final parts = s.split(':');
    return int.parse(parts.first) * 60 + int.parse(parts.last);
  }

  final time = minute((row['time'] as String).split('-').first);
  final slots = data.slots
      .where((s) => s.timeRange.contains(':') && s.sections.isNotEmpty)
      .toList();
  if (slots.isEmpty) return [1, 2];
  int distance(ScheduleSlot s) =>
      (minute(s.timeRange.split('-').first) - time).abs();
  slots.sort((a, b) => distance(a).compareTo(distance(b)));
  return slots.first.sections;
}

// Reuse matching local series, preserving their notes, colours and teachers.
// Only changed series become local overrides. The original school cache stays intact.
ScheduleEdits editsForCloud(SettingsStore store, Document doc) {
  final raw = store.originalSchedule!;
  final start = DateTime.parse(doc['start']);
  if (doc['term'] != raw.semester || start.weekday != 1) {
    throw const SyncFailure('学期不匹配，请先切换到对应学期');
  }
  final rows = (doc['rows'] as List).cast<Document>();
  if (rows.isEmpty || rows.length > 2500) throw const SyncFailure('课表数量异常');
  final pending = <String, List<Document>>{};
  for (final row in rows) {
    for (final k in ['name', 'room', 'date', 'time', 'period']) {
      if (row[k] is! String || (row[k] as String).length >= 300) {
        throw const FormatException('课表字段异常');
      }
    }
    final day = DateTime.parse(row['date']);
    if (day.toIso8601String().substring(0, 10) != row['date'] ||
        day.isBefore(start) ||
        day.difference(start).inDays >= 420 ||
        row['name'].trim().isEmpty) {
      throw const SyncFailure('课程日期或名称无效');
    }
    (pending[_identity(row)] ??= []).add(row);
  }
  var next = const ScheduleEdits();
  final base = next.series(raw);
  for (final entry in base.entries) {
    final c = entry.value;
    final one = ScheduleData(
      semester: raw.semester,
      timeModeId: raw.timeModeId,
      weekdays: raw.weekdays,
      slots: raw.slots,
      courses: [c],
      notes: const [],
      fetchedAt: raw.fetchedAt,
      weekCount: raw.maxWeek,
    );
    final keys = webRows(
      store.schedulePreferences.apply(one),
      start,
    ).map(_identity).toList();
    if (keys.every((key) => pending[key]?.isNotEmpty == true)) {
      for (final k in keys) {
        pending[k]!.removeLast();
      }
    } else {
      next = next.hide(entry.key);
    }
  }
  final groups = <String, Course>{};
  for (final row in pending.values.expand((rs) => rs)) {
    final date = DateTime.parse(row['date']);
    final week = SemesterCalendar.weekForDate(date, start);
    final sections = _sections(row, raw);
    final id = jsonEncode([
      row['name'],
      row['room'],
      date.weekday,
      sections,
      row['time'],
    ]);
    final existing = groups[id];
    if (existing != null && existing.weeks.contains(week)) {
      throw const SyncFailure('重复课程，未更改本机课表');
    }
    final source = store.schedule!.courses
        .where(
          (c) =>
              c.name == row['name'] &&
              c.day == date.weekday &&
              c.startSection == sections.first,
        )
        .firstOrNull;
    groups[id] = Course(
      name: row['name'],
      room: row['room'],
      day: date.weekday,
      sections: sections,
      weeks: [...?existing?.weeks, week],
      timeRange: row['time'],
      teacher: source?.teacher ?? '',
      note: source?.note ?? '',
      colorValue: source?.colorValue,
    );
  }
  for (final c in groups.values) {
    next = next.add(c);
  }
  final preview = store.schedulePreferences.apply(
    next.apply(raw, semesterStart: start),
  );
  final actual = webRows(preview, start).map(_identity).toList()..sort();
  final expected = rows.map(_identity).toList()..sort();
  if (jsonEncode(actual) != jsonEncode(expected)) {
    throw const SyncFailure('本机作息与云端不一致，已保留本机课表');
  }
  return next;
}
