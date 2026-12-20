import 'package:material_ui/material_ui.dart';

/// A small campus skyline drawn in the current theme's inks.
class CampusDrawing extends StatelessWidget {
  const CampusDrawing({super.key});

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: AspectRatio(
        aspectRatio: 3.1,
        child: CustomPaint(painter: _Skyline(Theme.of(context).colorScheme)),
      ),
    ),
  );
}

class _Skyline extends CustomPainter {
  const _Skyline(this.scheme);
  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 360);
    final ink = Paint()
      ..color = scheme.primary
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.45;
    final fill = Paint()..color = scheme.primaryContainer;
    void line(double x, double y, double u, double v) =>
        canvas.drawLine(Offset(x, y), Offset(u, v), ink);
    void block(double x, double y, double w, double h, {bool shade = false}) {
      final rect = Rect.fromLTWH(x, y, w, h);
      canvas.drawRect(rect, shade ? fill : (Paint()..color = scheme.surface));
      canvas.drawRect(rect, ink);
    }

    canvas.drawCircle(
      const Offset(263, 45),
      27,
      Paint()
        ..color = Color.lerp(scheme.primaryContainer, scheme.primary, .44)!,
    );
    for (final (x, y) in [(86.0, 29.0), (102.0, 21.0), (219.0, 40.0)]) {
      canvas.drawPath(
        Path()
          ..moveTo(x, y)
          ..relativeQuadraticBezierTo(4, 0, 6, 4)
          ..relativeQuadraticBezierTo(2, -5, 7, -6),
        ink,
      );
    }
    for (final (x, y) in [(29.0, 51.0), (298.0, 32.0)]) {
      canvas.drawPath(
        Path()
          ..moveTo(x, y)
          ..relativeLineTo(8, 0)
          ..relativeCubicTo(0, -8, 7, -9, 12, -6)
          ..relativeCubicTo(3, -11, 19, -10, 20, 2)
          ..relativeQuadraticBezierTo(7, -2, 9, 4)
          ..relativeLineTo(6, 0)
          ..close(),
        ink,
      );
    }
    for (final x in [68.0, 193.0]) {
      block(x, 64, 84, 39);
      block(x - 3, 60, 90, 4, shade: true);
      for (int i = 0; i < 7; i++) {
        for (int j = 0; j < 2; j++) {
          block(x + 6 + i * 11, 71.0 + j * 15, 5, 8, shade: true);
        }
      }
    }
    block(149, 39, 47, 64, shade: true);
    block(153, 35, 39, 68);
    block(150, 31, 45, 5, shade: true);
    canvas.drawPath(
      Path()
        ..moveTo(151, 30)
        ..lineTo(172, 17)
        ..lineTo(194, 30)
        ..close(),
      ink,
    );
    line(172, 17, 172, 5);
    line(173, 6, 185, 9);
    line(185, 9, 173, 12);
    canvas.drawCircle(const Offset(172.5, 50), 9, ink);
    line(172.5, 50, 172.5, 44);
    line(172.5, 50, 177, 52);
    for (int i = 0; i < 4; i++) {
      block(159.0 + i * 8, 66, 3, 13, shade: true);
    }
    block(165, 87, 15, 16, shade: true);
    line(172, 87, 172, 103);
    for (final (x, h) in [
      (40.0, 21.0),
      (58.0, 34.0),
      (105.0, 16.0),
      (244.0, 19.0),
      (288.0, 38.0),
      (310.0, 26.0),
    ]) {
      final tree = Rect.fromCenter(
        center: Offset(x, 96 - h / 2),
        width: h * .68,
        height: h,
      );
      canvas.drawOval(tree, fill);
      canvas.drawOval(tree, ink);
      line(x, 103, x, 91 - h * .32);
      line(x, 92, x + 4, 87);
    }
    line(15, 103, 345, 103);
    line(52, 109, 129, 109);
    line(205, 109, 266, 109);
    line(276, 109, 286, 109);
  }

  @override
  bool shouldRepaint(_Skyline oldDelegate) => scheme != oldDelegate.scheme;
}
