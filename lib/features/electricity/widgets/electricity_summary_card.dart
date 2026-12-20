import 'package:material_ui/material_ui.dart';

import '../../../core/models/electricity_balance.dart';
import '../../../core/models/room_ref.dart';
import '../../../core/ui/app_ui.dart';

class ElectricitySummaryCard extends StatelessWidget {
  const ElectricitySummaryCard({
    super.key,
    required this.balance,
    required this.room,
    required this.roomLabel,
    required this.updatedLabel,
    required this.loading,
    required this.onRefresh,
  });

  final ElectricityBalance? balance;
  final RoomRef? room;
  final String roomLabel;
  final String updatedLabel;
  final bool loading;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final ink = dark ? scheme.onPrimaryContainer : scheme.onPrimary;
    final paper = dark ? scheme.primaryContainer : scheme.primary;
    final degree = balance?.displayDegree ?? '';
    final roomName = room?.displayName ?? '';
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Ink(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [paper, Color.lerp(paper, ink, .16)!],
                begin: Alignment.centerLeft,
                end: Alignment.bottomRight,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 14, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.bolt_rounded, size: 23, color: ink),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '剩余电量',
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: ink,
                          ),
                        ),
                      ),
                      IconButton.filledTonal(
                        tooltip: '刷新',
                        onPressed: loading ? null : onRefresh,
                        style: IconButton.styleFrom(
                          backgroundColor: ink.withValues(alpha: .15),
                          foregroundColor: ink,
                        ),
                        icon: loading
                            ? SizedBox.square(
                                dimension: 19,
                                child: CircularProgressIndicator(
                                  color: ink,
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.refresh_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        flex: 6,
                        child: FittedBox(
                          alignment: AlignmentDirectional.centerStart,
                          fit: BoxFit.scaleDown,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.baseline,
                            textBaseline: TextBaseline.alphabetic,
                            children: [
                              Text(
                                degree.isEmpty ? '—' : degree,
                                style: TextStyle(
                                  color: ink,
                                  fontSize: 52,
                                  height: 1.08,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -1,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '度',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  color: ink,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 4,
                        child: Align(
                          alignment: AlignmentDirectional.bottomEnd,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 180),
                            child: AspectRatio(
                              aspectRatio: 340 / 146,
                              child: CustomPaint(
                                painter: _CampusPainter(
                                  ink: ink,
                                  paper: Color.lerp(paper, ink, .18)!,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (updatedLabel.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Icon(
                            Icons.schedule_rounded,
                            size: 15,
                            color: ink,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            updatedLabel,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: ink,
                              height: 1.55,
                              fontSize: 13,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
            child: Row(
              children: [
                const IconBadge(icon: Icons.apartment_rounded),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '用电房间',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        roomName.isEmpty ? roomLabel : roomName,
                        style: theme.textTheme.titleMedium,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CampusPainter extends CustomPainter {
  const _CampusPainter({required this.ink, required this.paper});

  final Color ink;
  final Color paper;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 340, size.height / 146);
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 2.1
      ..color = ink.withValues(alpha: .52);
    final fill = Paint()..color = paper;
    void line(double x, double y, double endX, double endY) =>
        canvas.drawLine(Offset(x, y), Offset(endX, endY), pen);

    // Sky and distant rooflines.
    canvas.drawCircle(
      const Offset(233, 52),
      19,
      Paint()..color = ink.withValues(alpha: .07),
    );
    canvas.drawPath(
      Path()
        ..moveTo(90, 42)
        ..lineTo(96, 42)
        ..cubicTo(97, 35, 103, 33, 109, 35)
        ..cubicTo(112, 21, 133, 23, 134, 37)
        ..quadraticBezierTo(143, 33, 147, 42)
        ..lineTo(158, 42)
        ..moveTo(115, 47)
        ..lineTo(138, 47),
      pen,
    );
    for (final bird in [const Offset(181, 28), const Offset(197, 19)]) {
      canvas.drawPath(
        Path()
          ..moveTo(bird.dx, bird.dy)
          ..relativeQuadraticBezierTo(4, 0, 6, 4)
          ..relativeQuadraticBezierTo(1, -4, 6, -5),
        pen,
      );
    }
    void dorm(double x, double roof, int bays) {
      final width = bays * 14.0 + 8;
      final wall = Rect.fromLTRB(x, roof, x + width, 138);
      canvas.drawRect(wall, fill);
      canvas.drawRect(wall, pen);
      line(x - 3, roof - 3, x + width + 3, roof - 3);
      line(x + 6, roof - 3, x + 6, roof - 9);
      line(x + 6, roof - 9, x + 21, roof - 9);
      line(x + 21, roof - 9, x + 21, roof - 3);
      for (var y = roof + 7; y < 134; y += 12) {
        for (var i = 0; i < bays; i++) {
          final window = Rect.fromLTWH(x + 7 + 14 * i, y, 6, 5);
          canvas.drawRect(window, pen);
          if (i.isEven) line(window.center.dx, y, window.center.dx, y + 5);
        }
      }
    }

    dorm(115, 105, 4);
    dorm(191, 79, 6);
    dorm(266, 93, 3);

    // Small trees in front of the dorms.
    pen.color = ink.withValues(alpha: .62);
    for (final x in <double>[20, 86, 102, 176, 190, 257, 315]) {
      final top = 94 + x % 23;
      final crown = Rect.fromLTRB(x - 8, top, x + 8, 131);
      canvas.drawOval(crown, fill);
      canvas.drawOval(crown, pen);
      line(x, top + 10, x, 138);
      line(x, top + 17, x + 4, top + 13);
    }

    // The two spans meet at the insulators on the crossarms.
    pen.color = ink.withValues(alpha: .82);
    for (final dx in <double>[-12, 12]) {
      canvas.drawPath(
        Path()
          ..moveTo(1, dx < 0 ? 28 : 40)
          ..quadraticBezierTo(23, 31, 53 + dx, 15)
          ..quadraticBezierTo(142, 87, 289 + dx * .6, 56)
          ..quadraticBezierTo(321, 51, 339, dx < 0 ? 35 : 44),
        pen,
      );
    }
    void pole(double x, double scale) {
      canvas.save();
      canvas.translate(x, 138);
      canvas.scale(scale);
      const shaft = Rect.fromLTWH(-2, -130, 4, 130);
      canvas.drawRect(shaft, fill);
      canvas.drawRect(shaft, pen);
      line(-17, -118, 17, -118);
      line(-14, -105, 14, -105);
      for (final side in <double>[-1, 1]) {
        line(12 * side, -123, 12 * side, -118);
        line(10 * side, -123, 14 * side, -123);
        line(14 * side, -118, 2 * side, -105);
        line(12 * side, -105, 2 * side, -94);
      }
      canvas.restore();
    }

    pole(289, 2 / 3);
    pole(53, 1);
    line(4, 138, 336, 138);
    line(29, 143, 65, 143);
    line(73, 143, 81, 143);
    line(268, 143, 304, 143);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CampusPainter oldDelegate) =>
      ink != oldDelegate.ink || paper != oldDelegate.paper;
}
