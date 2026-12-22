import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/course.dart';
import '../../core/models/schedule_data.dart';
import '../../core/schedule/schedule_changes.dart';
import '../../core/schedule/schedule_statistics.dart';
import '../../core/storage/settings_store.dart';
import '../../core/ui/app_ui.dart';
import '../calendar/campus_calendar.dart' show schoolTerm;
import '../report/semester_report.dart';

String _date(DateTime day) => '${day.year}年${day.month}月${day.day}日';
String _short(DateTime day) => '${day.month}月${day.day}日';
String _two(int value) => value.toString().padLeft(2, '0');
String _duration(int minutes) => minutes < 60
    ? '$minutes 分钟'
    : '${minutes ~/ 60} 小时${minutes % 60 == 0 ? '' : ' ${minutes % 60} 分钟'}';

class _Panel extends StatelessWidget {
  const _Panel(this.children, {this.color});
  final List<Widget> children;
  final Color? color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(18),
    margin: const EdgeInsets.only(bottom: 14),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(24),
      color: color ?? Theme.of(context).colorScheme.surfaceContainerLowest,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: children,
    ),
  );
}

class _Page extends StatelessWidget {
  const _Page(this.title, this.children);
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: children,
          ),
        ),
      ),
    ),
  );
}

class ChangesPage extends StatelessWidget {
  const ChangesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<SettingsStore>();
    final history = store.changeHistory;
    final data = store.originalSchedule;
    return _Page('课表变动', [
      _Panel([
        SectionLabel(text: data == null ? '尚未同步教务课表' : '${data.semester} 学期'),
        Text(
          history.isEmpty
              ? data == null
                    ? '首次同步后，后续教务课表的变动会显示在这里。'
                    : '本学期暂无教务课表变动'
              : '仅记录教务同步发现的变动，本地编辑不计入。保留最近 ${ScheduleChangeBatch.historyLimit} 批。',
        ),
      ], color: Theme.of(context).colorScheme.secondaryContainer),
      for (final batch in history) _Batch(batch),
    ]);
  }
}

class _Batch extends StatelessWidget {
  const _Batch(this.batch);
  final ScheduleChangeBatch batch;

  @override
  Widget build(BuildContext context) {
    final t = batch.fetchedAt.toLocal();
    return _Panel([
      SectionLabel(
        text:
            '${_date(t)} ${_two(t.hour)}:${_two(t.minute)} · ${batch.changes.length} 项',
      ),
      for (final change in batch.changes) ...[
        const Divider(),
        _ChangeDetails(change),
      ],
    ]);
  }
}

String _weeks(List<int> weeks) {
  final ranges = <String>[];
  var first = weeks.first;
  for (var i = 0; i < weeks.length; i++) {
    final w = weeks[i];
    if (i + 1 < weeks.length && weeks[i + 1] == w + 1) continue;
    ranges.add(first == w ? '$w' : '$first–$w');
    if (i + 1 < weeks.length) first = weeks[i + 1];
  }
  return '第${ranges.join('、')}周';
}

class _ChangeDetails extends StatelessWidget {
  const _ChangeDetails(this.change);
  final ScheduleChange change;

  String _description(Course c) => [
    '${_weeks(c.weeks)} ${ScheduleData.weekdayNames[c.day - 1]} ${c.periodLabel}',
    if (c.timeRange.isNotEmpty) c.timeRange,
    c.room.isEmpty ? '未注明教室' : c.room,
    if (c.teacher.isNotEmpty) c.teacher,
    if (c.flag.startsWith('停') && c.room != '停课') '停课',
  ].join(' · ');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final (label, bg, fg) = switch (change.kind) {
      ScheduleChangeKind.added => (
        '新增',
        colors.secondaryContainer,
        colors.onSecondaryContainer,
      ),
      ScheduleChangeKind.removed => (
        '移除',
        colors.tertiaryContainer,
        colors.onTertiaryContainer,
      ),
      ScheduleChangeKind.cancelled => (
        '停课',
        colors.errorContainer,
        colors.onErrorContainer,
      ),
      ScheduleChangeKind.room => (
        '换教室',
        colors.primaryContainer,
        colors.onPrimaryContainer,
      ),
      ScheduleChangeKind.moved => (
        '调课',
        colors.primaryContainer,
        colors.onPrimaryContainer,
      ),
    };
    return Column(
      spacing: 6,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            StatusBadge(label: label, background: bg, foreground: fg),
            Text(
              (change.after ?? change.before!).name,
              style: theme.textTheme.titleMedium,
            ),
          ],
        ),
        if (change.before case final c?)
          Text(
            '原安排　${_description(c)}',
            style: TextStyle(color: colors.onSurfaceVariant),
          ),
        if (change.after case final c?) Text('新安排　${_description(c)}'),
      ],
    );
  }
}

(Object, DateTime?, DateTime)? _statsKey;
ScheduleStatistics? _statsCache;

/// 全学期统计展开 20 周课次，build 里反复调用很贵；同一分钟内复用。
ScheduleStatistics courseStatistics(SettingsStore store, DateTime now) {
  final data = store.schedule!;
  final minute = DateTime(now.year, now.month, now.day, now.hour, now.minute);
  final key = (data, store.semesterStart, minute);
  if (_statsKey == key && _statsCache != null) return _statsCache!;
  final stats = _courseStatistics(store, now);
  _statsKey = key;
  _statsCache = stats;
  return stats;
}

ScheduleStatistics _courseStatistics(SettingsStore store, DateTime now) {
  final data = store.schedule!;
  final official = schoolTerm(data.semester);
  return ScheduleStatistics(
    schedule: data,
    semesterStart:
        store.semesterStart ??
        official?.start ??
        SemesterCalendar.defaultStart(data.semester),
    now: now,
    official: official,
  );
}

class StatisticsPage extends StatefulWidget {
  const StatisticsPage({super.key});

  @override
  State<StatisticsPage> createState() => _StatisticsPageState();
}

class _StatisticsPageState extends State<StatisticsPage> {
  Timer? _tick;
  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(minutes: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  String _countdown(int days) => days > 0
      ? '还有 $days 天'
      : days == 0
      ? '今天'
      : '已结束';

  @override
  Widget build(BuildContext context) {
    final store = context.watch<SettingsStore>();
    final data = store.schedule;
    if (data == null) {
      return const _Page('课程统计', [
        _Panel([Text('还没有课表。同步教务课表或添加课程后即可查看统计。')]),
      ]);
    }
    final official = schoolTerm(data.semester);
    final stats = courseStatistics(store, DateTime.now());
    final total = stats.total;
    final theme = Theme.of(context);
    final week = stats.currentWeek;
    final weekLabel = week == null
        ? (stats.today.isBefore(stats.start) ? '尚未开学' : '学期已结束')
        : '第 $week 周';
    final subjects = stats.subjects.entries.toList()
      ..sort((a, b) => b.value.remaining.compareTo(a.value.remaining));
    final peak = stats.byWeek.map((w) => w.sessions).reduce(math.max);
    return _Page('课程统计', [
      FilledButton.tonalIcon(
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute<void>(builder: (_) => const SemesterReportPage()),
        ),
        icon: const Icon(Icons.auto_stories_outlined),
        label: const Text('查看学期回顾'),
      ),
      _Panel([
        SectionLabel(
          text: '${data.semester} · ${stats.estimated ? '学期日期为估算' : '学校校历'}',
        ),
        Text(
          '$weekLabel · 共 ${stats.teachingWeeks} 周',
          style: theme.textTheme.titleLarge,
        ),
        Text('${_date(stats.start)} 至 ${_date(stats.end)}'),
        _Bar(stats.progress),
        Text(
          '学期进度 ${(stats.progress * 100).floor()}%　·　距学期结束 ${_countdown(stats.untilEnd)}',
        ),
        if (stats.lastDate case final last?)
          Text(
            '末课 ${_short(last)}　·　${total.remaining == 0 ? '已结束' : _countdown(stats.untilLast!)}',
          ),
        if (official != null &&
            store.semesterStart != null &&
            SemesterCalendar.mondayOf(official.start) != store.semesterStart)
          Text('课程日期按课表设置的 ${_date(store.semesterStart!)} 起算。'),
      ], color: theme.colorScheme.secondaryContainer),
      if (total.sessions == 0)
        const _Panel([Text('本学期暂无可统计的课程。')])
      else ...[
        _Panel([
          const SectionLabel(text: '课程进度'),
          Text(
            '本周 ${stats.thisWeek.sessions} 次，剩余 ${stats.thisWeek.remaining} 次',
            style: theme.textTheme.titleLarge,
          ),
          Text('学期共 ${total.sessions} 次，剩余 ${total.remaining} 次'),
          _Bar(total.finished / total.sessions),
          Text('总课时 ${total.sections} 节　·　已过 ${total.finishedSections} 节'),
          Text(
            total.unknownDuration == total.sessions
                ? '上课时长未知'
                : '已知时长 ${_duration(total.minutes)}　·　已过 ${_duration(total.finishedMinutes)}',
          ),
          if (total.unknownDuration > 0)
            Text('${total.unknownDuration} 次缺少完整时间，未计入时长。'),
          if (stats.unknownToday > 0)
            Text('今天有 ${stats.unknownToday} 次时间不详，暂计入剩余课次。'),
        ]),
        _Panel([
          SectionLabel(text: '本月安排 · ${stats.today.month} 月'),
          Text(
            '早八 ${stats.early} 次　·　晚课 ${stats.evening} 次',
            style: theme.textTheme.titleMedium,
          ),
          Text(
            '早八按 9 点前开课，晚课按 18 点及以后开课。${stats.monthUnknown == 0 ? '' : '本月另有 ${stats.monthUnknown} 次开课时间不详。'}',
          ),
          const Divider(),
          Text('最忙日期　${_date(stats.busiestDate!)}，共 ${stats.busiestCount} 次'),
          Text(
            '学期内最长连续无课 ${stats.longestBreak} 天${stats.breakStart == null ? '' : '　${_short(stats.breakStart!)} 至 ${_short(stats.breakEnd!)}'}',
          ),
        ]),
        _Panel([
          const SectionLabel(text: '各科剩余'),
          for (final entry in subjects) ...[
            const Divider(),
            Text(
              [
                entry.key.$1,
                if (entry.key.$2.isNotEmpty) entry.key.$2,
              ].join(' · '),
              style: theme.textTheme.titleMedium,
            ),
            Text(
              '剩余 ${entry.value.remaining} / ${entry.value.sessions} 次　·　${entry.value.remainingSections} / ${entry.value.sections} 节',
            ),
          ],
        ]),
        _Panel([
          const SectionLabel(text: '每周课次趋势'),
          for (final (index, w) in stats.byWeek.indexed)
            LayoutBuilder(
              builder: (context, constraints) {
                final current = stats.timetableWeek == index + 1;
                final bar = _Bar(w.sessions / peak, current: current);
                final label = Text(
                  '第 ${_two(index + 1)} 周',
                  style: current ? theme.textTheme.titleSmall : null,
                );
                final count = Text('${w.sessions} 次');
                if (constraints.maxWidth <
                    MediaQuery.textScalerOf(context).scale(220)) {
                  return Column(
                    spacing: 4,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        children: [label, count],
                      ),
                      bar,
                    ],
                  );
                }
                return Row(
                  spacing: 12,
                  children: [
                    label,
                    Expanded(child: bar),
                    count,
                  ],
                );
              },
            ),
        ]),
        Text(
          '按当前课表统计，含本地课程和活动，排除隐藏项和明确停课。同日同课、同教师、同教室的连续节次合计一次，结束后计入已过课时。时长按已知上课时段计算，可能含节间休息。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    ]);
  }
}

class _Bar extends StatelessWidget {
  const _Bar(this.value, {this.current = false});
  final double value;
  final bool current;
  @override
  Widget build(BuildContext context) => LinearProgressIndicator(
    minHeight: 8,
    borderRadius: BorderRadius.circular(8),
    value: value,
    color: current
        ? Theme.of(context).colorScheme.tertiary
        : Theme.of(context).colorScheme.secondary,
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh,
  );
}
