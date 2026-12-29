import '../models/schedule_data.dart';

/// The only fields shared with the web client. Never serialize ScheduleData wholesale.
List<Map<String, String>> webRows(ScheduleData data, DateTime? start) {
  final monday = SemesterCalendar.mondayOf(
    start ?? SemesterCalendar.defaultStart(data.semester),
  );
  final first = DateTime.utc(monday.year, monday.month, monday.day);
  final rows = <Map<String, String>>[];
  for (final c in data.courses) {
    if (c.day < 1 || c.day > 7 || c.name.trim().isEmpty) continue;
    final weeks = c.weeks.isEmpty
        ? List.generate(data.maxWeek, (i) => i + 1)
        : c.weeks.toSet();
    final time = c.timeRange.isEmpty
        ? ScheduleSlot.rangeFor(data.slots, c.sections)
        : c.timeRange;
    for (final w in weeks) {
      if (w < 1 || w > 60) continue;
      rows.add({
        'date': first
            .add(Duration(days: (w - 1) * 7 + c.day - 1))
            .toIso8601String()
            .substring(0, 10),
        'time': time.replaceAll(' ', ''),
        'name': c.name,
        'room': c.room,
        'period': '第 $w 周 ${c.periodLabel}'.trim(),
      });
    }
  }
  rows.sort(
    (a, b) => ('${a['date']} ${a['time']} ${a['name']}').compareTo(
      '${b['date']} ${b['time']} ${b['name']}',
    ),
  );
  if (rows.isEmpty ||
      rows.length > 2500 ||
      rows.any((r) => r.values.any((s) => s.length >= 300))) {
    throw const FormatException('课表为空或超出网页容量');
  }
  return rows;
}
