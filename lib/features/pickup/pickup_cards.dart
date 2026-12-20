part of 'pickup_screen.dart';

class _PickupEmptyCard extends StatelessWidget {
  const _PickupEmptyCard();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        child: Row(
          children: [
            Expanded(
              flex: 3,
              child: Text(
                '输入订单号查询取餐信息',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 128),
                  child: AspectRatio(
                    aspectRatio: 180 / 128,
                    child: CustomPaint(painter: _LockerPainter(scheme)),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HistoryTile extends StatelessWidget {
  const _HistoryTile({
    required this.entry,
    required this.onTap,
    required this.onDelete,
  });

  final PickupHistoryEntry entry;
  final VoidCallback? onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final subtitle = [
      '订单尾号 ${entry.orderTail}',
      if (!entry.isElsewhere && entry.box.isNotEmpty) '柜门 ${entry.box}',
    ].join(' · ');
    final note = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    return InkWell(
      onTap: onTap,
      onLongPress: onDelete,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 6,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Text(entry.title, style: theme.textTheme.titleMedium),
                      _statusBadge(
                        scheme,
                        entry.statusLabel,
                        entry.saved,
                        entry.isElsewhere,
                      ),
                    ],
                  ),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Text(subtitle, style: note),
                      Text(_historyTimeLabel(entry.queriedAt), style: note),
                    ],
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: '复制订单号',
              onPressed: () => _copy(context, entry.orderSn, '订单号'),
              icon: Icon(Icons.copy_rounded, size: 18, color: scheme.primary),
            ),
          ],
        ),
      ),
    );
  }
}

String _historyTimeLabel(DateTime time) {
  final now = DateTime.now();
  if (DateUtils.isSameDay(time, now)) return DateFormat('HH:mm').format(time);
  if (time.year == now.year) return DateFormat('MM-dd').format(time);
  return DateFormat('yy-MM-dd').format(time);
}

StatusBadge _statusBadge(
  ColorScheme scheme,
  String label,
  int? saved,
  bool elsewhere,
) {
  final color = elsewhere
      ? scheme.tertiary
      : saved == 0
      ? scheme.secondary
      : scheme.onSurfaceVariant;
  return StatusBadge(
    label: label,
    background: color.withValues(alpha: .1),
    foreground: color,
  );
}

Future<void> _copy(BuildContext context, String text, String label) async {
  var message = '$label已复制';
  try {
    await Clipboard.setData(ClipboardData(text: text));
  } catch (_) {
    message = '复制失败，请重试';
  }
  if (context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }
}

class _PickupTicket extends StatelessWidget {
  const _PickupTicket({required this.result});

  final PickupResult result;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cabinet = result.cabinet;
    final title = result.isElsewhere
        ? result.otherCabinet
        : cabinet?.name.isNotEmpty == true
        ? cabinet!.name
        : '取餐柜';
    final status = result.isElsewhere
        ? '在其他柜机'
        : switch (result.saved) {
            0 => '在柜中',
            1 => '已取走',
            _ => '状态未知',
          };
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            child: Row(
              children: [
                Icon(
                  Icons.inventory_2_outlined,
                  size: 21,
                  color: scheme.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Text(title, style: theme.textTheme.titleMedium),
                      _statusBadge(
                        scheme,
                        status,
                        result.saved,
                        result.isElsewhere,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, indent: 18, endIndent: 18),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('订单尾号 ${pickupOrderTail(result.orderSn)}', style: muted),
                const SizedBox(height: 6),
                if (result.isElsewhere)
                  Text('请前往该智能柜取餐', style: muted)
                else if (result.inCabinet) ...[
                  Text('取件码', style: muted),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: FittedBox(
                          alignment: Alignment.centerLeft,
                          fit: BoxFit.scaleDown,
                          child: Text(
                            result.pickupCode.isEmpty ? '—' : result.pickupCode,
                            style: TextStyle(
                              fontSize: 46,
                              letterSpacing: 2,
                              height: 1.1,
                              fontWeight: FontWeight.w700,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                              color: scheme.primary,
                            ),
                          ),
                        ),
                      ),
                      if (result.pickupCode.isNotEmpty)
                        IconButton(
                          tooltip: '复制取件码',
                          onPressed: () =>
                              _copy(context, result.pickupCode, '取件码'),
                          color: scheme.primary,
                          icon: const Icon(Icons.copy_rounded, size: 21),
                        ),
                    ],
                  ),
                ] else
                  Text(result.pickedUp ? '外卖已取走' : '订单状态未知', style: muted),
                if (!result.isElsewhere && cabinet != null) ...[
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Icon(
                        Icons.sensor_door_outlined,
                        size: 18,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 6),
                      Text('柜门', style: muted),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          cabinet.box.isEmpty ? '—' : cabinet.box,
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                    ],
                  ),
                  if (cabinet.scene.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.place_outlined,
                          size: 18,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 6),
                        Expanded(child: Text(cabinet.scene, style: muted)),
                      ],
                    ),
                  ],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LockerPainter extends CustomPainter {
  const _LockerPainter(this.scheme);
  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 180, size.height / 128);
    canvas.drawCircle(
      const Offset(116, 58),
      48,
      Paint()..color = scheme.tertiary.withValues(alpha: .1),
    );
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 2.3
      ..color = scheme.primary.withValues(alpha: .76);
    void line(double x, double y, double endX, double endY) =>
        canvas.drawLine(Offset(x, y), Offset(endX, endY), pen);
    void box(double x, double y, double width, double height, double radius) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, y, width, height),
          Radius.circular(radius),
        ),
        pen,
      );
    }

    line(9, 114, 169, 114);
    line(21, 120, 41, 120);
    line(133, 120, 149, 120);
    box(32, 14, 84, 100, 6);
    box(39, 21, 70, 15, 3);
    line(45, 28, 57, 28);
    line(97, 28, 102, 28);
    for (double x = 39; x <= 75; x += 36) {
      for (double y = 42; y <= 86; y += 22) {
        box(x, y, 33, 19, 2);
        line(x + 25, y + 7, x + 25, y + 11);
      }
    }
    pen.color = scheme.tertiary;
    final bag = Path()
      ..moveTo(99, 66)
      ..lineTo(145, 66)
      ..lineTo(151, 114)
      ..lineTo(93, 114)
      ..close();
    canvas.drawPath(
      bag,
      Paint()
        ..color = Color.alphaBlend(
          scheme.tertiary.withValues(alpha: .1),
          scheme.surface,
        ),
    );
    canvas.drawPath(bag, pen);
    canvas.drawPath(
      Path()
        ..moveTo(111, 72)
        ..cubicTo(108, 43, 136, 43, 133, 72),
      pen,
    );
    line(139, 67, 141, 105);
    line(141, 105, 134, 114);
    line(141, 105, 150, 113);
    canvas.drawPath(
      Path()
        ..moveTo(107, 91)
        ..quadraticBezierTo(116, 111, 125, 91)
        ..close(),
      pen,
    );
    line(116, 85, 116, 90);
    line(128, 26, 136, 18);
    line(132, 36, 144, 34);
    line(15, 48, 23, 48);
    line(19, 44, 19, 52);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LockerPainter oldDelegate) =>
      scheme != oldDelegate.scheme;
}
