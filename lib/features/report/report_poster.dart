import 'package:material_ui/material_ui.dart';

import '../../core/ui/campus_drawing.dart';
import '../calendar/calendar_data.dart' show dateKey;
import 'report_data.dart';

String _duration(int minutes) => [
  if (minutes >= 60) '${minutes ~/ 60} 小时',
  if (minutes % 60 > 0) '${minutes % 60} 分钟',
].join(' ');

String _percent(double ratio) {
  if (ratio > 0 && ratio < .01) return '<1%';
  if (ratio < 1 && ratio > .99) return '>99%';
  return '${(ratio * 100).round()}%';
}

/// Nothing interactive lives inside this widget. The scroll view and its
/// clipping layer are above the boundary, so the PNG includes the footer.
class ReportPoster extends StatelessWidget {
  const ReportPoster(this.data, {super.key, required this.archived});

  final SemesterReportData data;
  final bool archived;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final t = data.total;
    final task = data.assignments, power = data.power;
    final date = data.busiestDate;
    final generated = data.generated;
    final time =
        '${generated.hour.toString().padLeft(2, '0')}:${generated.minute.toString().padLeft(2, '0')}';
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            colors.primaryContainer,
            colors.surface,
            colors.secondaryContainer,
          ],
          stops: const [0, .28, 1],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            Text(
              archived ? 'NEWCLASS   /   学期档案' : 'NEWCLASS   /   我的学期回顾',
              textAlign: TextAlign.center,
              style: theme.textTheme.labelLarge?.copyWith(
                color: colors.onPrimaryContainer,
                letterSpacing: 1.6,
              ),
            ),
            const CampusDrawing(),
            Text(
              data.term,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge,
            ),
            Text(
              '${dateKey(data.start)} 至 ${dateKey(data.end)}\n${data.estimated ? '根据课表估算' : '学校校历'} · 截至 ${dateKey(generated)} $time',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
            if (t.sessions == 0)
              const _Panel('课表', [Text('这份课表还没有可统计的课程。')])
            else ...[
              _Panel('课表上的 ${data.classDays} 天', [
                _Headline('${t.finished} / ${t.sessions} 次', colors.primary),
                _Bar(t.finished / t.sessions, colors.primary),
                Text('已结束 / 全学期排课 · ${data.subjects} 门课，共 ${t.sections} 节'),
                Text(
                  '按课表时间计算，不代表出勤。${data.unknownToday == 0 ? '' : '今天有 ${data.unknownToday} 次时间不详，暂计入剩余。'}',
                ),
                const Divider(),
                Text(
                  data.timed == 0
                      ? '上课时长未知'
                      : '已知排课时长  ${_duration(t.minutes)}',
                  style: theme.textTheme.titleMedium,
                ),
                Text(
                  '时长覆盖率 ${_percent(data.timed / t.sessions)}（${data.timed} / ${t.sessions} 次）',
                ),
                if (t.unknownDuration > 0)
                  Text('${t.unknownDuration} 次缺少完整时间，未计入时长。'),
              ]),
              _Panel('每周的节奏', [
                Text(
                  '第 ${data.weeks.indexOf(data.peak) + 1} 周最忙，共 ${data.peak} 次课',
                  style: theme.textTheme.titleMedium,
                ),
                _WeeklyChart(data),
                if (date != null)
                  Text(
                    '最忙的一天是 ${date.month} 月 ${date.day} 日，排了 ${data.busiestCount} 次课。',
                  ),
                const Divider(),
                if (data.unknownStart == t.sessions)
                  const Text('缺少开课时间，无法统计早八和晚课。')
                else ...[
                  Text(
                    '早八 ${data.early} 次   ·   晚课 ${data.evening} 次',
                    style: theme.textTheme.titleMedium,
                  ),
                  Text(
                    '早八按 9 点前开课，晚课按 18 点及以后开课。${data.unknownStart == 0 ? '' : '另有 ${data.unknownStart} 次开课时间未知。'}',
                  ),
                ],
              ]),
              _Panel('排课最多的课程', [
                for (final (i, course) in data.leaders.indexed) ...[
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          course.name ?? '课程 ${i + 1}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      Text('  ${course.sessions} 次'),
                    ],
                  ),
                  _Bar(
                    course.sessions / data.leaders.first.sessions,
                    [colors.primary, colors.secondary, colors.tertiary][i],
                  ),
                ],
                Text(
                  '同名不同教师分开统计。${data.leaders.first.name == null ? '课程名称已隐藏。' : ''}',
                ),
              ]),
            ],
            if (archived)
              const _Panel('关于这份档案', [Text('本次回顾只使用归档课表。作业、待办和电量历史未归档。')])
            else ...[
              _Panel('作业与待办', [
                if (task == null)
                  const Text('暂时无法读取作业与待办。')
                else if (task.total == 0)
                  const Text('本学期暂无到期记录。')
                else ...[
                  _Headline(
                    '完成率 ${_percent(task.done / task.total)}',
                    colors.secondary,
                  ),
                  _Bar(task.done / task.total, colors.secondary),
                  Text(
                    '已完成 ${task.done} / ${task.total} 项，其中 ${task.onTime} 项按时完成。',
                  ),
                  Text('逾期未完成 ${task.overdue} 项 · 待完成且未到期 ${task.upcoming} 项'),
                  if (task.linked > 0)
                    Text('关联课程的作业完成 ${task.linkedDone} / ${task.linked} 项。'),
                  const Text('按本学期截止日期统计，包含独立待办。重复任务只计已生成的记录。'),
                ],
              ]),
              _Panel('宿舍电量', [
                if (power?.decrease case final amount?) ...[
                  _Headline('${amount.toStringAsFixed(2)} 度', colors.tertiary),
                  const Text('有效区间的读数降幅合计，不能代表整学期实际用电。'),
                ] else
                  const Text('有效记录不足，暂不汇总电量降幅。'),
                if (power != null &&
                    (power.drops + power.gaps + power.rises > 0)) ...[
                  Text(
                    '有效下降区间 ${power.drops} 段，覆盖学期已过时间的 ${_percent(power.coverage)}。',
                  ),
                  Text('已排除 ${power.rises} 段上升和 ${power.gaps} 段间隔过长或异常的读数。'),
                ],
                const Text(
                  '仅计学期内同一宿舍、变化间隔不超过 48 小时的下降记录。至少跨 3 个下降日且累计满 72 小时才汇总。学校读数可能延迟。',
                ),
              ]),
            ],
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                [
                  '课表按第 1 周周一 ${dateKey(data.monday)} 起算。',
                  '同日同课、同教师同地点的连续节次合并，已排除停课。',
                  '仅依据本机现有记录。',
                ].join(),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSecondaryContainer,
                ),
              ),
            ),
            Text(
              'NEWCLASS    ·    学期回顾',
              textAlign: TextAlign.center,
              style: theme.textTheme.labelLarge?.copyWith(
                color: colors.onSecondaryContainer,
                letterSpacing: 1.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel(this.title, this.children);
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 9,
        children: [
          Text(title, style: theme.textTheme.titleLarge),
          ...children,
        ],
      ),
    );
  }
}

class _Headline extends StatelessWidget {
  const _Headline(this.text, this.ink);
  final String text;
  final Color ink;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: Theme.of(context).textTheme.headlineMedium
        ?.copyWith(color: ink, fontWeight: FontWeight.w800),
  );
}

class _Bar extends StatelessWidget {
  const _Bar(this.fraction, this.color);
  final double fraction;
  final Color color;

  @override
  Widget build(BuildContext context) => LinearProgressIndicator(
    value: fraction,
    color: color,
    backgroundColor: color.withValues(alpha: .12),
    minHeight: 8,
    borderRadius: BorderRadius.circular(20),
    stopIndicatorRadius: 0,
  );
}

class _WeeklyChart extends StatelessWidget {
  const _WeeklyChart(this.data);
  final SemesterReportData data;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      children: [
        Semantics(
          label: '每周课次 ${data.weeks.join('、')}',
          child: SizedBox(
            height: 80,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final count in data.weeks)
                  Expanded(
                    child: FractionallySizedBox(
                      widthFactor: .72,
                      child: Container(
                        height: 3 + 77 * count / data.peak,
                        decoration: BoxDecoration(
                          color: count == 0
                              ? colors.outlineVariant
                              : count == data.peak
                              ? colors.tertiary
                              : colors.secondary,
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('第 1 周'),
            if (data.weeks.length > 1) Text('第 ${data.weeks.length} 周'),
          ],
        ),
      ],
    );
  }
}
