import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;

import '../desktop/files.dart';

import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/course.dart';
import '../../core/models/schedule_data.dart';
import 'schedule_layout.dart';

Future<bool> saveScheduleExport(String name, Uint8List bytes) async =>
    defaultTargetPlatform == TargetPlatform.windows
    ? saveDesktop(name, bytes)
    : await const MethodChannel(
            'newclass/native',
          ).invokeMethod<bool>('saveExport', {'name': name, 'bytes': bytes}) ??
          false;

String _date(DateTime d) => '${d.year}${_two(d.month)}${_two(d.day)}';
String _two(int n) => n.toString().padLeft(2, '0');
String _timestamp(DateTime d) =>
    '${_date(d)}T${_two(d.hour)}${_two(d.minute)}${_two(d.second)}Z';
String _escape(String text) => text
    .replaceAll('\\', r'\\')
    .replaceAll(RegExp(r'\r\n?|\n'), r'\n')
    .replaceAll(',', r'\,')
    .replaceAll(';', r'\;');

// RFC 5545 limits content lines to 75 octets, including continuation spaces.
String _fold(String line) {
  if (utf8.encode(line).length <= 75) return line;
  final out = StringBuffer();
  var length = 0;
  for (final rune in line.runes) {
    final bytes = rune < 128
        ? 1
        : rune < 2048
        ? 2
        : rune < 65536
        ? 3
        : 4;
    if (length + bytes > 75) {
      out.write('\r\n ');
      length = 1;
    }
    out.writeCharCode(rune);
    length += bytes;
  }
  return out.toString();
}

/// Emit individual events so parity, skipped weeks and moves survive import.
/// The campus observes UTC+8. Missing clock times become dated all-day entries.
Uint8List scheduleCalendar(
  ScheduleData data,
  DateTime semesterStart, {
  DateTime? now,
}) {
  final lines = <String>[
    'BEGIN:VCALENDAR',
    'VERSION:2.0',
    'PRODID:-//NewClass//Schedule//ZH',
    'CALSCALE:GREGORIAN',
  ];
  final stamp = _timestamp((now ?? DateTime.now()).toUtc());
  final monday = SemesterCalendar.mondayOf(semesterStart);
  final term = DateTime.utc(monday.year, monday.month, monday.day);
  final clock = RegExp(
    r'^([01]?\d|2[0-3]):([0-5]\d)\s*-\s*([01]?\d|2[0-3]):([0-5]\d)$',
  );
  final maxWeek = data.maxWeek;
  for (final (index, c) in data.courses.indexed) {
    final weeks = c.weeks.isEmpty
        ? List.generate(maxWeek, (i) => i + 1)
        : c.weeks.toSet();
    final time = clock.firstMatch(c.timeRange.trim());
    for (final w in weeks) {
      final date = term.add(Duration(days: (w - 1) * 7 + c.day - 1));
      final uid = jsonEncode([
        data.semester,
        c.editId.isEmpty ? index : c.editId,
        c.movedFromWeek ?? w,
        if (c.makeupFrom != null) ...['makeup', _date(date), c.movedFromWeek],
      ]);
      lines.addAll([
        'BEGIN:VEVENT',
        'UID:${sha256.convert(utf8.encode(uid))}@newclass',
        'DTSTAMP:$stamp',
      ]);
      DateTime at(int i) => date.add(
        Duration(
          hours: int.parse(time![i]!) - 8,
          minutes: int.parse(time[i + 1]!),
        ),
      );
      if (time != null && at(3).isAfter(at(1))) {
        lines.addAll([
          'DTSTART:${_timestamp(at(1))}',
          'DTEND:${_timestamp(at(3))}',
        ]);
      } else {
        lines.addAll([
          'DTSTART;VALUE=DATE:${_date(date)}',
          'DTEND;VALUE=DATE:${_date(date.add(const Duration(days: 1)))}',
        ]);
      }
      final details = [
        '第 $w 周 ${c.periodLabel}',
        if (c.flag == 'P') '调课',
        c.teacher,
        c.note,
      ].where((s) => s.isNotEmpty).join('\n');
      lines.addAll([
        'SUMMARY:${_escape(c.name)}',
        if (c.room.isNotEmpty) 'LOCATION:${_escape(c.room)}',
        'DESCRIPTION:${_escape(details)}',
        'END:VEVENT',
      ]);
    }
  }
  lines.add('END:VCALENDAR');
  return utf8.encode('${lines.map(_fold).join('\r\n')}\r\n');
}

/// Render the full week off screen. Neither scroll controller nor viewport
/// clipping participates in this layout.
Future<Uint8List> scheduleWeekImage(
  ScheduleData data,
  DateTime semesterStart,
  int week,
) async {
  final start = SemesterCalendar.startOfWeek(semesterStart, week);
  final slots = data.slots.isEmpty ? ScheduleSlot.fallback : data.slots;
  final days = [
    for (var day = 1; day <= 7; day++)
      layoutScheduleDay(day, data.coursesFor(week: week, day: day), slots),
  ];
  const axis = 144.0, top = 188.0, column = 244.0;
  const ink = Color(0xff22304a);
  const muted = Color(0xff596780);
  final left = [axis];
  for (final day in days) {
    final count = day.fold(1, (n, p) => math.max(n, p.columns));
    left.add(left.last + column * count);
  }
  final width = left.last;
  final painters = <TextPainter>[];
  TextPainter text(
    String label,
    double width,
    double size,
    Color color, {
    bool bold = false,
    bool center = false,
  }) {
    final p = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: color,
          fontSize: size,
          height: 1.32,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
        ),
      ),
      textDirection: TextDirection.ltr,
      textAlign: center ? TextAlign.center : TextAlign.left,
    )..layout(minWidth: width, maxWidth: width);
    painters.add(p);
    return p;
  }

  final blocks = <PlacedCourse, (TextPainter, TextPainter, Color)>{};
  var row = 226.0;
  for (final (i, day) in days.indexed) {
    for (final p in day) {
      final Course c = p.course;
      final tone = scheduleCourseColors(c, dark: false);
      final w = (left[i + 1] - left[i]) / p.columns - 40;
      final title = text(
        '${c.flag == 'P' ? '调 · ' : ''}${c.name}',
        w,
        28,
        tone.ink,
        bold: true,
      );
      final body = text(
        [
          c.room,
          c.teacher,
          c.timeRange,
          c.note,
        ].where((s) => s.isNotEmpty).join('\n'),
        w,
        22,
        tone.ink,
      );
      row = math.max(
        row,
        (title.height + body.height + 58) / (p.end - p.start + 1),
      );
      blocks[p] = (title, body, tone.paper);
    }
  }
  final height = top + slots.length * row + 12;
  // Bound both the texture dimensions and the peak pixel buffer size.
  final scale = math.min(
    1.0,
    math.min(
      4096 / math.max(width, height),
      math.sqrt(10000000 / (width * height)),
    ),
  );
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..scale(scale)
    ..drawColor(const Color(0xffffffff), BlendMode.src);
  final grid = Paint()
    ..color = const Color(0xffdce2ec)
    ..strokeWidth = 2;
  text(
    '第 $week 周课表    ${data.semester}',
    width - 60,
    38,
    ink,
    bold: true,
  ).paint(canvas, const Offset(30, 22));
  for (var i = 0; i < 7; i++) {
    final date = start.add(Duration(days: i));
    text(
      '${ScheduleData.weekdayNames[i]}  ${date.month}/${date.day}',
      left[i + 1] - left[i],
      26,
      muted,
      center: true,
      bold: true,
    ).paint(canvas, Offset(left[i], 116));
    canvas.drawLine(Offset(left[i], 96), Offset(left[i], height - 12), grid);
  }
  for (final (i, s) in slots.indexed) {
    final y = top + row * i;
    canvas.drawLine(Offset(0, y), Offset(width, y), grid);
    final label = text(
      [
        s.sections.isEmpty ? s.label : s.sections.join('·'),
        ...s.timeRange.split('-'),
      ].where((s) => s.isNotEmpty).join('\n'),
      axis,
      25,
      muted,
      center: true,
    );
    label.paint(canvas, Offset(0, y + (row - label.height) / 2));
  }
  for (final e in blocks.entries) {
    final p = e.key;
    final (title, body, paper) = e.value;
    final w = (left[p.day] - left[p.day - 1]) / p.columns;
    final rect = Rect.fromLTWH(
      left[p.day - 1] + w * p.column,
      top + row * p.start,
      w,
      row * (p.end - p.start + 1),
    ).deflate(6);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(16)),
      Paint()..color = paper,
    );
    title.paint(canvas, rect.topLeft + const Offset(14, 16));
    body.paint(canvas, rect.topLeft + Offset(14, 24 + title.height));
  }
  final picture = recorder.endRecording();
  for (final p in painters) {
    p.dispose();
  }
  return _encodePng(picture, (width * scale).ceil(), (height * scale).ceil());
}

/// Record exactly the same canvas as the portrait preview, independent of the
/// device pixel ratio, scrolling, and the editor's rounded preview clipping.
Future<Uint8List> scheduleWallpaperImage(CustomPainter painter, Size size) {
  if (!size.isFinite ||
      size.isEmpty ||
      size.longestSide > 4096 ||
      size.width * size.height > 10000000) {
    throw ArgumentError.value(size, 'size');
  }
  final recorder = ui.PictureRecorder();
  painter.paint(Canvas(recorder), size);
  return _encodePng(
    recorder.endRecording(),
    size.width.ceil(),
    size.height.ceil(),
  );
}

Future<Uint8List> _encodePng(ui.Picture picture, int width, int height) async {
  try {
    final image = await picture.toImage(width, height);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError('图片编码失败');
      return Uint8List.sublistView(data);
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}
