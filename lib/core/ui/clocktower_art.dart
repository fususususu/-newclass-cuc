import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Decorative corner of the current lesson card. Text remains in the layout.
class ClocktowerArt extends StatelessWidget {
  const ClocktowerArt({super.key, this.alpha = 1});

  /// 透明度直接乘进画笔颜色：此前外层 Opacity 每帧 saveLayer
  /// 离屏合成整块插画，滚动掉帧。静态插画再套 RepaintBoundary
  /// 栅格缓存，滚动只平移图层。
  final double alpha;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: RepaintBoundary(
      child: CustomPaint(
        painter: _ClocktowerPainter(alpha),
        size: Size.infinite,
      ),
    ),
  );
}

class _ClocktowerPainter extends CustomPainter {
  const _ClocktowerPainter(this.alpha);
  final double alpha;

  Color _tint(Color color) =>
      alpha >= 1 ? color : color.withValues(alpha: color.a * alpha);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    const snow = Color(0xFFE9F3FF);
    const light = Color(0xFFC8DFFF);
    const wall = Color(0xFFA3C5FF);
    const shade = Color(0xFF7199E5);
    const blue = Color(0xFF527CD5);
    final paint = Paint();
    void box(double x, double y, double w, double h, Color color) =>
        canvas.drawRect(Rect.fromLTWH(x, y, w, h), paint..color = _tint(color));
    void dot(double x, double y, double r, Color color) =>
        canvas.drawCircle(Offset(x, y), r, paint..color = _tint(color));
    void stroke(double x, double y, double u, double v, Color color) =>
        canvas.drawLine(
          Offset(x, y),
          Offset(u, v),
          paint
            ..color = _tint(color)
            ..strokeWidth = 1.45
            ..strokeCap = StrokeCap.round,
        );
    void cloud(double x, double y, double scale) {
      const mist = Color(0x448DCBFF);
      final path = Path()
        ..moveTo(x, y)
        ..relativeQuadraticBezierTo(0, -9 * scale, 11 * scale, -9 * scale)
        ..relativeCubicTo(
          5 * scale,
          -22 * scale,
          28 * scale,
          -19 * scale,
          30 * scale,
          -4 * scale,
        )
        ..relativeQuadraticBezierTo(12 * scale, 0, 14 * scale, 13 * scale)
        ..close();
      canvas.drawPath(path, paint..color = _tint(mist));
    }

    void wing(double x, double y, double w) {
      box(x, y, w, 174 - y, wall);
      box(x - 2, y - 3, w + 4, 4, light);
      box(x, y + 2, w, 3, shade);
      for (var i = x + 4; i + 4 < x + w; i += 8) {
        for (var j = y + 10; j < 170; j += 14) {
          box(i, j, 4, 9, shade);
        }
      }
    }

    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final scale = math.min(size.width / 187, size.height / 144);
    canvas.translate(size.width - 374 * scale, size.height - 174 * scale);
    canvas.scale(scale);
    cloud(278, 58, .92);
    cloud(197, 99, .74);
    cloud(345, 87, .8);
    for (final (x, y, s) in [
      (240.0, 45.0, 1.0),
      (218.0, 53.0, .65),
      (334.0, 75.0, .72),
    ]) {
      stroke(x - 6 * s, y - 2 * s, x, y + s, snow);
      stroke(x, y + s, x + 5 * s, y - 3 * s, snow);
    }
    for (final (x, y) in [
      (211.0, 131.0),
      (236.0, 116.0),
      (324.0, 99.0),
      (355.0, 92.0),
    ]) {
      box(x, y, 26, 174 - y, const Color(0x55618BDD));
    }
    wing(219, 126, 65);
    wing(300, 119, 78);
    wing(247, 109, 43);
    wing(310, 105, 28);
    box(277, 76, 37, 92, light);
    box(304, 76, 10, 92, wall);
    box(273, 72, 44, 5, snow);
    box(281, 62, 28, 10, light);
    box(302, 62, 7, 10, wall);
    stroke(295, 52, 295, 39, snow);
    canvas.drawPath(
      Path()
        ..moveTo(295, 39)
        ..lineTo(306, 42)
        ..lineTo(295, 45)
        ..close(),
      paint..color = _tint(const Color(0xFFFFD489)),
    );
    canvas.drawPath(
      Path()
        ..moveTo(277, 63)
        ..lineTo(295, 50)
        ..lineTo(313, 63)
        ..close(),
      paint..color = _tint(snow),
    );
    dot(291, 93, 10.6, blue);
    dot(291, 93, 9.4, snow);
    stroke(291, 87, 291, 93, blue);
    stroke(291, 93, 295, 96, blue);
    for (var x = 281.0; x < 302; x += 8) {
      box(x, 110, 4, 32, shade);
    }
    box(268, 143, 55, 31, light);
    box(266, 140, 60, 4, snow);
    for (var x = 274.0; x < 318; x += 9) {
      dot(x + 3, 152, 3, shade);
      box(x, 152, 6, 22, shade);
    }
    for (var i = 0; i < 17; i++) {
      final x = 204.0 + i * 12;
      if (x > 266 && x < 326) continue;
      final y = 165 + 6 * math.cos(i * .96);
      dot(x, y, 10.0 + i % 6, blue);
      dot(x + 4, y + 9, 12, const Color(0xFF456CCA));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ClocktowerPainter oldDelegate) =>
      alpha != oldDelegate.alpha;
}
