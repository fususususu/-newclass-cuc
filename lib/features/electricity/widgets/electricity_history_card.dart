import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/models/electricity_history.dart';
import 'electricity_step_chart.dart';

class ElectricityHistoryCard extends StatefulWidget {
  const ElectricityHistoryCard({
    super.key,
    required this.history,
    required this.now,
  });

  final ElectricityHistory history;
  final DateTime now;

  @override
  State<ElectricityHistoryCard> createState() => _ElectricityHistoryCardState();
}

class _ElectricityHistoryCardState extends State<ElectricityHistoryCard> {
  int _days = 7;
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final note = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    final history = widget.history;
    final now = widget.now.toLocal();
    final start = DateTime(now.year, now.month, now.day - _days + 1);
    final estimate = history.estimate(now);
    final daily = <DateTime, List<ElectricityChange>>{};
    for (final change in history.changes) {
      final at = change.detectedAt;
      if (at.isBefore(start) || at.isAfter(now)) continue;
      (daily[DateUtils.dateOnly(at)] ??= []).add(change);
    }
    final dates = daily.keys.toList().reversed;
    final recharged = daily.values
        .expand((changes) => changes)
        .any((change) => change.possibleRecharge);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('剩余电量趋势', style: theme.textTheme.titleLarge),
                SegmentedButton<int>(
                  showSelectedIcon: false,
                  style: SegmentedButton.styleFrom(
                    side: BorderSide.none,
                    backgroundColor: colors.surfaceContainerLow,
                    foregroundColor: colors.onSurfaceVariant,
                    selectedBackgroundColor: colors.primaryContainer,
                    selectedForegroundColor: colors.onPrimaryContainer,
                  ),
                  segments: const [
                    ButtonSegment(value: 7, label: Text('7 天')),
                    ButtonSegment(value: 30, label: Text('30 天')),
                  ],
                  selected: {_days},
                  onSelectionChanged: (selection) => setState(() {
                    _days = selection.single;
                    _expanded = false;
                  }),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text('学校读数可能延迟十几个小时，变化按发现时间记录。', style: note),
            const SizedBox(height: 16),
            if (daily.isNotEmpty) ...[
              ElectricityStepChart(history: history, start: start, end: now),
              if (recharged) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    Icon(
                      Icons.add_circle_rounded,
                      size: 16,
                      color: colors.tertiary,
                    ),
                    const SizedBox(width: 4),
                    Text('疑似充值', style: note),
                  ],
                ),
              ],
              const SizedBox(height: 16),
            ] else ...[
              Text('近 $_days 天暂无电量变化记录', style: theme.textTheme.bodyMedium),
              const SizedBox(height: 8),
            ],
            if (estimate == null)
              Text(
                history.isStale(now)
                    ? '读数过旧，已暂停预测。请等待新的电量变化。'
                    : '样本不足，需满 3 天有效记录，且至少 3 天观察到电量下降。',
                style: note,
              )
            else ...[
              _UsageFigures(estimate: estimate),
              const SizedBox(height: 8),
              Text('用电量按日均值折算，已排除疑似充值和长时间缺测。', style: note),
              if (estimate.advisory case final message?) ...[
                const SizedBox(height: 8),
                Text(
                  message,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.tertiary,
                  ),
                ),
              ],
            ],
            if (daily.isNotEmpty) ...[
              const Divider(height: 28),
              Text('每日观察到的变化', style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              for (final date in dates.take(_expanded ? daily.length : 3))
                _DailyRow(date: date, changes: daily[date]!),
              if (daily.length > 3)
                TextButton(
                  onPressed: () => setState(() => _expanded = !_expanded),
                  child: Text(_expanded ? '收起' : '查看全部 ${daily.length} 天'),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _UsageFigures extends StatelessWidget {
  const _UsageFigures({required this.estimate});
  final ElectricityEstimate estimate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final items = [
      ('日均用电', '${estimate.dailyUsage.toStringAsFixed(2)} 度'),
      ('近 7 天估算', '${estimate.weeklyUsage.toStringAsFixed(1)} 度'),
      ('预计剩余', '${estimate.remainingDays.toStringAsFixed(1)} 天'),
    ];
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final vertical =
              box.maxWidth < MediaQuery.textScalerOf(context).scale(246);
          return Wrap(
            runSpacing: 8,
            children: [
              for (final (label, value) in items)
                SizedBox(
                  width: vertical ? box.maxWidth : box.maxWidth / 3,
                  child: Center(
                    child: Wrap(
                      direction: vertical ? Axis.horizontal : Axis.vertical,
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: vertical ? 12 : 3,
                      children: [
                        Text(
                          label,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        Text(
                          value,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: colors.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _DailyRow extends StatelessWidget {
  const _DailyRow({required this.date, required this.changes});
  final DateTime date;
  final List<ElectricityChange> changes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    var decrease = 0.0;
    var increase = 0.0;
    for (final change in changes) {
      if (change.possibleRecharge) {
        increase += change.delta;
      } else {
        decrease -= change.delta;
      }
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            DateFormat('MM/dd').format(date),
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 12,
              runSpacing: 4,
              children: [
                if (changes.any((change) => change.missingData))
                  Text('跨日缺测', style: theme.textTheme.bodySmall),
                if (decrease > 0) Text('−${decrease.toStringAsFixed(2)} 度'),
                if (increase > 0)
                  Text(
                    '疑似充值 +${increase.toStringAsFixed(2)} 度',
                    style: TextStyle(color: theme.colorScheme.tertiary),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
