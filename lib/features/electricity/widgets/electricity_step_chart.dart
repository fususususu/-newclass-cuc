import 'dart:math' as math;

import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

import '../../../core/models/electricity_history.dart';

class ElectricityStepChart extends StatelessWidget {
  const ElectricityStepChart({
    super.key,
    required this.history,
    required this.start,
    required this.end,
  });

  final ElectricityHistory history;
  final DateTime start;
  final DateTime end;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      label: '剩余电量阶梯图，单位为度。各日变化见下方明细。',
      image: true,
      child: CustomPaint(
        size: const Size(double.infinity, 156),
        painter: _StepPainter(
          history,
          start,
          end,
          theme.colorScheme,
          theme.textTheme.labelSmall!.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _StepPainter extends CustomPainter {
  const _StepPainter(
    this.history,
    this.start,
    this.end,
    this.colors,
    this.style,
  );

  final ElectricityHistory history;
  final DateTime start;
  final DateTime end;
  final ColorScheme colors;
  final TextStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    final span = end.difference(start).inMicroseconds;
    if (span <= 0 || size.width < 100) return;
    final changes = history.changes
        .where(
          (change) =>
              !change.detectedAt.isBefore(start) &&
              !change.detectedAt.isAfter(end),
        )
        .toList();
    if (changes.isEmpty) return;
    final first = changes.first.before;
    final showFirst =
        !changes.first.missingData || !first.lastSeen.isBefore(start);
    final levels = [
      if (showFirst) first.degree,
      for (final change in changes) change.after.degree,
    ];
    final low = levels.reduce(math.min);
    final high = levels.reduce(math.max);
    final range = high - low;
    final decimals = range < 1
        ? 2
        : range < 10
        ? 1
        : 0;
    final axis = Paint()..color = colors.outlineVariant;
    final line = Paint()
      ..color = colors.secondary
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    final point = Paint()..color = colors.secondary;
    final marker = Paint()..color = colors.tertiary;
    final plus = Paint()
      ..color = colors.surfaceContainerLowest
      ..strokeWidth = 1.5;
    final plot = Rect.fromLTRB(48, 10, size.width - 7, size.height - 30);
    double x(DateTime time) =>
        plot.left +
        plot.width * (time.difference(start).inMicroseconds / span).clamp(0, 1);
    double y(double value) => range == 0
        ? plot.center.dy
        : plot.bottom - plot.height * ((value - low) / range);
    void label(String text, Offset center) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(
        canvas,
        Offset(
          math.min(center.dx - painter.width / 2, size.width - painter.width),
          center.dy - painter.height / 2,
        ),
      );
      painter.dispose();
    }

    for (var i = 0; i <= 2; i++) {
      if (range == 0 && i != 1) continue;
      final value = low + range * (i / 2);
      final dy = y(value);
      canvas.drawLine(Offset(plot.left, dy), Offset(plot.right, dy), axis);
      label('${value.toStringAsFixed(decimals)}度', Offset(20, dy));
    }
    final date = DateFormat('M/d');
    for (final time in [
      start,
      start.add(Duration(microseconds: span ~/ 2)),
      end,
    ]) {
      label(date.format(time), Offset(x(time), size.height - 9));
    }

    // Extend confirmed readings only to their last query. Break the line across
    // long unobserved intervals and never extrapolate the last step to now.
    final path = Path();
    if (showFirst) {
      path.moveTo(x(first.firstSeen), y(first.degree));
      path.lineTo(x(first.lastSeen), y(first.degree));
      canvas.drawCircle(Offset(x(first.firstSeen), y(first.degree)), 3, point);
    }
    for (final change in changes) {
      final dx = x(change.detectedAt);
      final dy = y(change.after.degree);
      if (change.missingData) {
        path.moveTo(dx, dy);
      } else {
        path.lineTo(dx, y(change.before.degree));
        path.lineTo(dx, dy);
      }
      path.lineTo(x(change.after.lastSeen), dy);
    }
    canvas.drawPath(path, line);
    for (final change in changes) {
      final center = Offset(x(change.detectedAt), y(change.after.degree));
      if (change.possibleRecharge) {
        canvas.drawCircle(center, 6, marker);
        const dx = Offset(3.5, 0);
        const dy = Offset(0, 3.5);
        canvas.drawLine(center - dx, center + dx, plus);
        canvas.drawLine(center - dy, center + dy, plus);
      } else if (change.missingData ||
          change == changes.last ||
          changes.length < 20) {
        canvas.drawCircle(center, 3, point);
      }
    }
  }

  @override
  bool shouldRepaint(_StepPainter old) =>
      old.history != history ||
      old.start != start ||
      old.end != end ||
      old.colors != colors ||
      old.style != style;
}
