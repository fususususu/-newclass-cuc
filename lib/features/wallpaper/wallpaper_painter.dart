import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/models/schedule_data.dart';
import '../../theme/app_background.dart';
import '../../theme/background_settings.dart';
import '../../theme/palette.dart';
import '../schedule/schedule_layout.dart';

enum WallpaperTarget {
  lock('锁屏', .28, .10),
  home('桌面', .09, .25);

  const WallpaperTarget(this.label, this.top, this.bottom);
  final String label;
  final double top, bottom;
}

Size wallpaperSize(Size screen) {
  final ratio = screen.isEmpty ? 2.0 : screen.longestSide / screen.shortestSide;
  return Size(1080, (1080 * ratio.clamp(1.3, 2.6)).roundToDouble());
}

/// All dimensions below are in 1080-wide output pixels. Lock and home layouts
/// leave room for the system clock and launcher dock respectively.
class WallpaperPainter extends CustomPainter {
  const WallpaperPainter({
    required this.target,
    required this.data,
    required this.start,
    required this.week,
    required this.palette,
    required this.mode,
    required this.photo,
    required this.style,
  });

  final WallpaperTarget target;
  final ScheduleData data;
  final DateTime start;
  final int week;
  final AppPalette palette;
  final Brightness mode;
  final BackgroundPhoto? photo;
  final BackgroundStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final contrast = photo?.contrast(style, size);
    final brightness = contrast?.mode ?? mode;
    final dark = brightness == Brightness.dark;
    final colors = palette.colors(brightness);
    final ink = photo == null
        ? colors.ink
        : dark
        ? Colors.white
        : Colors.black;
    final height = size.height * 1080 / size.width;
    final view = Size(1080, height);
    canvas.save();
    canvas.scale(size.width / 1080);
    canvas.drawRect(
      Offset.zero & view,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [colors.header, colors.paper, colors.header],
        ).createShader(Offset.zero & view),
    );
    if (photo != null) {
      PhotoPainter(photo!, style, contrast!.veil).paint(canvas, view);
    }

    void panel(Rect rect, Color color, double radius) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(radius)),
        Paint()..color = color,
      );
    }

    void label(
      String text,
      Rect rect,
      double font, {
      bool bold = false,
      int lines = 1,
    }) {
      if (text.isEmpty || rect.isEmpty) return;
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontSize: font,
            height: 1.15,
            color: ink,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
        maxLines: lines,
        ellipsis: '…',
      )..layout(minWidth: rect.width, maxWidth: rect.width);
      canvas.save();
      canvas.clipRect(rect);
      painter.paint(
        canvas,
        Offset(rect.left, rect.center.dy - painter.height / 2),
      );
      canvas.restore();
      painter.dispose();
    }

    final monday = SemesterCalendar.startOfWeek(start, week);
    String date(int day) {
      final d = monday.add(Duration(days: day));
      return '${d.month}/${d.day}';
    }

    final top = target.top * height;
    final bottom = height * (1 - target.bottom);
    final panelRect = Rect.fromLTRB(32, top, 1048, bottom);
    panel(panelRect, colors.paper.withValues(alpha: style.opacity), 44);
    label(
      '第 $week 周课表   ·   ${date(0)} – ${date(6)}',
      Rect.fromLTWH(60, top + 16, 960, 68),
      40,
      bold: true,
    );
    final slots = data.slots.isEmpty ? ScheduleSlot.fallback : data.slots;
    final days = [
      for (var day = 1; day <= 7; day++)
        layoutScheduleDay(day, data.coursesFor(week: week, day: day), slots),
    ];
    final weights = [
      for (final day in days) day.fold(1, (n, p) => math.max(n, p.columns)),
    ];
    final unit = 876 / weights.reduce((a, b) => a + b);
    final gridTop = top + 178;
    final row = (bottom - 24 - gridTop) / slots.length;
    final rule = Paint()
      ..color = ink.withValues(alpha: .18)
      ..strokeWidth = 2;
    for (final (i, slot) in slots.indexed) {
      final y = gridTop + row * i;
      canvas.drawLine(Offset(52, y), Offset(1028, y), rule);
      final name = slot.sections.isEmpty ? slot.label : slot.sections.join('·');
      final times = slot.timeRange.split('-');
      final showTime = row >= 92 && times.length == 2;
      label(
        showTime ? '$name\n${times.first.trim()}\n${times.last.trim()}' : name,
        Rect.fromLTWH(52, y, 96, row),
        math.min(23.0, row * .68),
        lines: showTime ? 3 : 1,
      );
    }
    var left = 152.0;
    for (final (i, day) in days.indexed) {
      final width = unit * weights[i];
      label(
        '周${'一二三四五六日'[i]}\n${date(i)}',
        Rect.fromLTWH(left, top + 88, width, 82),
        27,
        bold: true,
        lines: 2,
      );
      for (final placed in day) {
        final c = placed.course;
        final w = width / placed.columns;
        final rect = Rect.fromLTWH(
          left + w * placed.column,
          gridTop + placed.start * row,
          w,
          (placed.end - placed.start + 1) * row,
        ).deflate(4);
        if (rect.isEmpty) continue;
        final course = scheduleCourseColors(c, dark: dark);
        final paper = palette == AppPalette.mono
            ? colors.header
            : Color.lerp(course.paper, colors.header, .32)!;
        panel(rect, paper.withValues(alpha: style.opacity), 16);
        final font = math.min(
          28.0,
          math.min((rect.width - 8) / 3, (rect.height - 6) / 1.2),
        );
        if (font <= 0) continue;
        final available = math.max(
          1,
          ((rect.height - 12) / (font * 1.2)).floor(),
        );
        final roomLines = c.room.isEmpty || available < 3
            ? 0
            : available >= 5
            ? 2
            : 1;
        final roomHeight = roomLines * font * 1.1;
        final title = Rect.fromLTRB(
          rect.left + 4,
          rect.top + 3,
          rect.right - 4,
          rect.bottom - 3 - roomHeight,
        );
        label(
          '${c.flag == 'P' ? '调·' : ''}${c.name}',
          title,
          font,
          bold: true,
          lines: available - roomLines,
        );
        if (roomLines > 0) {
          label(
            c.room,
            Rect.fromLTWH(title.left, title.bottom, title.width, roomHeight),
            font * .83,
            lines: roomLines,
          );
        }
      }
      left += width;
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(WallpaperPainter old) =>
      target != old.target ||
      data != old.data ||
      start != old.start ||
      week != old.week ||
      palette != old.palette ||
      mode != old.mode ||
      photo != old.photo ||
      style != old.style;
}
