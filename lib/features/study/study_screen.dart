import 'package:flutter/foundation.dart' show ValueListenable;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/storage/settings_store.dart';
import '../../core/ui/app_ui.dart';
import '../calendar/campus_calendar.dart';
import '../exams/exam_center.dart';
import '../friends/friends.dart';
import '../report/semester_report.dart';
import '../schedule/insights.dart';
import '../schedule/schedule_preferences.dart';
import '../search/global_search.dart';
import '../tasks/task_store.dart';
import '../tasks/tasks.dart';

class StudyScreen extends StatefulWidget {
  const StudyScreen({
    super.key,
    this.now = DateTime.now,
    this.active = true,
    this.visibility,
  });

  final DateTime Function() now;

  /// 在主壳中隐藏时为 false：停掉分钟 tick，避免后台重建。
  final bool active;

  /// 主壳下发的稳定可见性监听器，切 tab 不翻转构造参数整页重建。
  final ValueListenable<bool>? visibility;

  @override
  State<StudyScreen> createState() => _StudyScreenState();
}

class _StudyScreenState extends State<StudyScreen> {
  Timer? _tick;
  DateTime? _lastMinute;

  // 隐藏时 store notify（同步保存）不再整页重建：返回上次
  // 构建的同一 widget 实例跳过子树，重新可见时补刷一次。
  // 预热后学习/设置页常驻，同步完成 notify 原本会让所有
  // 隐藏页陪跑重建，与可见页抢帧。
  Widget? _cachedBuild;
  bool _dirtyWhileHidden = false;

  bool get _visible => widget.visibility?.value ?? widget.active;

  @override
  void initState() {
    super.initState();
    widget.visibility?.addListener(_onVisibilityChanged);
  }

  void _onVisibilityChanged() {
    _syncTick();
    if (!_visible) return;
    if (_dirtyWhileHidden) {
      _dirtyWhileHidden = false;
      _cachedBuild = null;
      setState(() {});
      return;
    }
    // 重新可见且跨分钟才刷新统计，同分钟切回零重建。
    final now = widget.now();
    final minute = DateTime(now.year, now.month, now.day, now.hour, now.minute);
    if (_lastMinute != minute) {
      _lastMinute = minute;
      setState(() {});
    }
  }

  void _syncTick() {
    _tick?.cancel();
    _tick = null;
    if (_visible && ModalRoute.isCurrentOf(context) == true) {
      _tick = Timer.periodic(
        const Duration(minutes: 1),
        (_) => setState(() {}),
      );
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTick();
    if (ModalRoute.isCurrentOf(context) == true) {
      // read 而非 watch：store 变化不连带整页重建（build 内已 watch）。
      final tasks = TaskStore.of(context.read<SettingsStore>());
      if (!tasks.ready) unawaited(tasks.ensureLoaded());
    }
  }

  @override
  void didUpdateWidget(StudyScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visibility != widget.visibility) {
      oldWidget.visibility?.removeListener(_onVisibilityChanged);
      widget.visibility?.addListener(_onVisibilityChanged);
    }
    if (oldWidget.active != widget.active && widget.visibility == null) {
      _onVisibilityChanged();
    }
  }

  @override
  void dispose() {
    widget.visibility?.removeListener(_onVisibilityChanged);
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsStore>();
    final cached = _cachedBuild;
    if (!_visible && cached != null) {
      _dirtyWhileHidden = true;
      return cached;
    }
    final tasks = TaskStore.of(settings);
    final colors = Theme.of(context).colorScheme;
    final now = widget.now();
    _lastMinute = DateTime(now.year, now.month, now.day, now.hour, now.minute);
    final stats = settings.schedule == null
        ? null
        : courseStatistics(settings, now);
    final summaries = [
      ListenableBuilder(
        listenable: tasks,
        builder: (context, _) {
          final pending = tasks.items.where((item) => !item.done);
          final due = pending.where(
            (item) => DateUtils.isSameDay(item.due, now),
          );
          return _Summary(
            title: '作业与待办',
            icon: Icons.checklist_rounded,
            color: colors.primary,
            value: !tasks.ready
                ? '读取中…'
                : tasks.failed
                ? '读取失败'
                : '${pending.length} 项待完成',
            detail: tasks.ready && !tasks.failed
                ? '今日到期 ${due.length} 项'
                : '查看待办',
            page: const TasksPage(),
          );
        },
      ),
      _Summary(
        title: '课程统计',
        icon: Icons.bar_chart_rounded,
        color: colors.secondary,
        value: stats == null ? '暂无课表' : '本周剩 ${stats.thisWeek.remaining} 次',
        detail: stats == null
            ? '同步或添加后查看'
            : '学期进度 ${(stats.progress * 100).floor()}%',
        page: const StatisticsPage(),
      ),
    ];
    return _cachedBuild = SafeArea(
      child: LayoutBuilder(
        builder: (context, bounds) {
          final scaler = MediaQuery.textScalerOf(context);
          final available = bounds.maxWidth - 40;
          final narrow = available < 12 + 2 * (72 + scaler.scale(15) * 5);
          final wide = available >= 16 + 2 * (102 + scaler.scale(16) * 9);
          return ListView(
            key: const PageStorageKey('study'),
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            children: [
              PageHeader(
                title: '学习',
                actions: [
                  IconButton.filled(
                    style: IconButton.styleFrom(
                      backgroundColor: colors.surfaceContainerLowest,
                      foregroundColor: colors.onSurface,
                    ),
                    tooltip: '全局搜索',
                    onPressed: () => showGlobalSearch(context),
                    icon: const Icon(Icons.search_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              StudyExamEntry(now:now),
              if (narrow)
                Column(
                  spacing: 10,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: summaries,
                )
              else
                Row(
                  spacing: 12,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final card in summaries) Expanded(child: card),
                  ],
                ),
              const SizedBox(height: 24),
              Flex(
                direction: wide ? Axis.horizontal : Axis.vertical,
                crossAxisAlignment: wide
                    ? CrossAxisAlignment.start
                    : CrossAxisAlignment.stretch,
                spacing: wide ? 16 : 24,
                children: [
                  for (final group in const [
                    _Group('日程与自习', [
                      (
                        '校历与倒计时',
                        Icons.event_available_outlined,
                        CalendarPage(),
                      ),
                      ('好友课表', Icons.people_outline_rounded, FriendsPage()),
                    ]),
                    _Group('课表与学期', [
                      ('课表变动', Icons.swap_horiz_rounded, ChangesPage()),
                      (
                        '学期回顾',
                        Icons.auto_stories_outlined,
                        SemesterReportPage(),
                      ),
                      (
                        '课表偏好与学期存档',
                        Icons.tune_rounded,
                        SchedulePreferencesPage(),
                      ),
                    ]),
                  ])
                    if (wide) Expanded(child: group) else group,
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

void _open(BuildContext context, Widget page) => Navigator.push<void>(
  context,
  MaterialPageRoute<void>(builder: (_) => page),
);

class _Summary extends StatelessWidget {
  const _Summary({
    required this.title,
    required this.icon,
    required this.color,
    required this.value,
    required this.detail,
    required this.page,
  });

  final String title, value, detail;
  final IconData icon;
  final Color color;
  final Widget page;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      clipBehavior: Clip.hardEdge,
      child: InkWell(
        onTap: () => _open(context, page),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, color: color, size: 21),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(title, style: theme.textTheme.titleSmall),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: colors.outline,
                    size: 18,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                value,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                detail,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group(this.title, this.links);
  final String title;
  final List<(String, IconData, Widget)> links;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final accents = [colors.primary, colors.secondary, colors.tertiary];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 3, bottom: 12),
          child: SectionLabel(text: title),
        ),
        Card(
          clipBehavior: Clip.hardEdge,
          child: Column(
            children: [
              for (final (i, (label, icon, page)) in links.indexed) ...[
                if (i != 0) const Divider(height: 1, indent: 66, endIndent: 16),
                ListTile(
                  contentPadding: const EdgeInsets.fromLTRB(16, 4, 12, 4),
                  horizontalTitleGap: 12,
                  leading: IconBadge(
                    icon: icon,
                    size: 38,
                    radius: 12,
                    background: accents[i].withValues(alpha: .11),
                    color: accents[i],
                  ),
                  title: Text(label, style: theme.textTheme.titleMedium),
                  trailing: Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: colors.outline,
                  ),
                  onTap: () => _open(context, page),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
