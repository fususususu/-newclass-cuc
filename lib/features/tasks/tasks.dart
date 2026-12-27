import 'dart:async';
import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/course.dart';
import '../../core/models/schedule_data.dart';
import '../../core/storage/settings_store.dart';
import '../../core/ui/app_ui.dart';
import '../schedule/cat_profile.dart';
import 'task_images.dart';
import 'task_model.dart';
import 'task_store.dart';

part 'task_editor.dart';
part 'task_views.dart';
part 'task_share.dart';

Future<void> openTaskDetail(BuildContext context, String id) async {
  final store = TaskStore.of(context.read<SettingsStore>());
  final owner = store.session;
  await store.ensureLoaded();
  if (!context.mounted || owner != store.session) return;
  final task = store.items.where((item) => item.id == id).firstOrNull;
  if (task == null) {
    _message(context, store.failed ? '读取待办失败' : '待办已不存在');
    return;
  }
  await _edit(context, store, original: task);
}

// Startup, resume and account changes all refresh both account projections.
Future<void> syncTasks(SettingsStore store) async {
  await Future.wait([syncCatWidget(store), TaskStore.of(store).sync()]);
}

Future<void> openCourseTask(BuildContext context, Course course) async {
  final settings = context.read<SettingsStore>();
  final schedule = settings.schedule;
  if (schedule == null || !schedule.courses.contains(course)) {
    _message(context, '课表已更新，请重新打开');
    return;
  }
  await _edit(
    context,
    TaskStore.of(settings),
    course: TaskCourse.link(schedule, course),
  );
}

/// 仅打开草稿。报名、选课等必须由学生本人另行办理。
Future<void> draftNoticeTask(
  BuildContext context, {
  required String title,
  required String note,
  DateTime? personalDeadline,
}) => _edit(
  context,
  TaskStore.of(context.read<SettingsStore>()),
  share: TaskShareData(title, note, const [], false),
  suggestedDue: personalDeadline,
);

void _message(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

String _date(DateTime value) => DateFormat('yyyy年M月d日').format(value);
String _time(DateTime value) => DateFormat('HH:mm').format(value);
String _deadline(DateTime due, DateTime now) {
  final date = switch (due) {
    _ when DateUtils.isSameDay(due, now) => '今天',
    _ when DateUtils.isSameDay(due, DateUtils.addDaysToDate(now, 1)) => '明天',
    _ when due.year == now.year => DateFormat('M月d日').format(due),
    _ => _date(due),
  };
  return '$date ${_time(due)}';
}

String _courseLabel(TaskCourse link, ScheduleData? schedule) {
  final current = link.resolve(schedule);
  return current == null
      ? '${link.name} · ${link.semester} · 关联已失效'
      : current.name;
}

class TasksPage extends StatelessWidget {
  const TasksPage({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsStore>();
    final store = TaskStore.of(settings);
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('作业与待办'),
          actions: [
            IconButton(
              tooltip: '新建待办',
              icon: const Icon(Icons.add_rounded),
              onPressed: settings.isConfigured
                  ? () => _edit(context, store)
                  : null,
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: '待完成'),
              Tab(text: '已归档'),
              Tab(text: '日历'),
            ],
          ),
        ),
        body: _TaskContent(
          store: store,
          builder: (items) => _TaskViews(
            key: ValueKey(store.session),
            store: store,
            items: items,
          ),
        ),
      ),
    );
  }
}

class _TaskContent extends StatelessWidget {
  const _TaskContent({required this.store, required this.builder});
  final TaskStore store;
  final Widget Function(List<TaskItem>) builder;

  @override
  Widget build(BuildContext context) {
    if (!store.settings.isConfigured) {
      return const Center(child: Text('请先配置教务账号'));
    }
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        if (!store.ready) {
          unawaited(store.ensureLoaded());
          return const Center(child: Text('正在读取待办…'));
        }
        if (store.failed) {
          return Center(
            child: TextButton(
              onPressed: store.sync,
              child: const Text('读取待办失败，点击重试'),
            ),
          );
        }
        return builder(store.items);
      },
    );
  }
}

class _TaskList extends StatelessWidget {
  const _TaskList({
    required this.store,
    required this.now,
    required this.done,
    required this.tasks,
    required this.byPriority,
    required this.course,
  });
  final TaskStore store;
  final DateTime now;
  final bool done;
  final List<TaskItem> tasks;
  final bool byPriority;
  final TaskCourse? course;

  String _section(TaskItem item) {
    if (byPriority) return '${item.priority.label}优先级';
    if (done) return '${_date(item.completedAt!)} 完成';
    if (item.due.isBefore(now)) return '已逾期';
    return DateUtils.isSameDay(item.due, now) ? '今天截止' : '稍后截止';
  }

  @override
  Widget build(BuildContext context) {
    if (tasks.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconBadge(
              icon: done ? Icons.inventory_2_outlined : Icons.task_alt_rounded,
            ),
            const SizedBox(height: 12),
            Text(done ? '完成的待办会保存在这里' : '暂无待完成事项'),
            if (!done)
              TextButton(
                onPressed: () => _edit(context, store, course: course),
                child: const Text('添加待办'),
              ),
          ],
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 32),
      itemCount: tasks.length,
      itemBuilder: (context, i) => Column(
        children: [
          if (i == 0 || _section(tasks[i]) != _section(tasks[i - 1]))
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 16, 8, 6),
              child: SectionLabel(text: _section(tasks[i])),
            ),
          Card(
            child: _TaskRow(store: store, item: tasks[i], now: now),
          ),
        ],
      ),
    );
  }
}

class TasksCard extends StatelessWidget {
  const TasksCard({super.key, required this.now});
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsStore>();
    final store = TaskStore.of(settings);
    void openList() => Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => const TasksPage()),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: openList,
                borderRadius: BorderRadius.circular(12),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 3, vertical: 10),
                  child: SectionLabel(text: '作业与待办'),
                ),
              ),
            ),
            IconButton(
              tooltip: '新建待办',
              color: Theme.of(context).colorScheme.primary,
              onPressed: settings.isConfigured
                  ? () => _edit(context, store)
                  : null,
              icon: const Icon(Icons.add_rounded),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: _TaskContent(
              store: store,
              builder: (items) {
                final tomorrow = DateUtils.addDaysToDate(now, 1);
                final due = items
                    .where((t) => !t.done && t.due.isBefore(tomorrow))
                    .toList();
                if (due.isEmpty) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 10, vertical: 16),
                    child: Text('今天没有待完成事项'),
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (i, task) in due.take(3).indexed) ...[
                      if (i > 0) const Divider(indent: 12, endIndent: 12),
                      _TaskRow(
                        store: store,
                        item: task,
                        now: now,
                        compact: true,
                      ),
                    ],
                    if (due.length > 3)
                      TextButton(
                        onPressed: openList,
                        child: Text('另有 ${due.length - 3} 项，查看清单'),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _TaskRow extends StatelessWidget {
  const _TaskRow({
    required this.store,
    required this.item,
    required this.now,
    this.compact = false,
  });
  final TaskStore store;
  final TaskItem item;
  final DateTime now;
  final bool compact;

  Future<void> _change(
    BuildContext context,
    TaskSession owner, {
    bool delete = false,
  }) async {
    if (delete) {
      final confirmed = await showDialog<bool>(
        animationStyle: AnimationStyle.noAnimation,
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('删除待办？'),
          content: Text(item.weekly ? '将删除本次及之后的重复待办，已归档的记录会保留。' : '删除后无法恢复。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('删除'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    try {
      if (delete) {
        await store.delete(owner, item);
      } else {
        await store.toggle(owner, item);
      }
    } catch (_) {
      if (context.mounted) _message(context, '待办未能更新，请重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    final owner = store.session;
    final late = !item.done && item.due.isBefore(now);
    final details = [
      if (item.priority != TaskPriority.normal) '${item.priority.label}优先级',
      if (late) '逾期',
      _deadline(item.due, now),
      if (item.weekly) '每周',
      if (item.subtasks.isNotEmpty)
        '子任务 ${item.completedSteps}/${item.subtasks.length}',
      if (item.images.isNotEmpty) '${item.images.length} 张图片',
      if (item.documents.isNotEmpty) '${item.documents.length} 份文档',
    ];
    final check = Tooltip(
      message: item.done ? '重新打开' : '标记完成',
      child: Checkbox(
        shape: const CircleBorder(),
        value: item.done,
        onChanged: (_) => _change(context, owner),
      ),
    );
    if (compact) {
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      final dark = theme.brightness == Brightness.dark;
      final due = item.due;
      final dueLabel = late
          ? '逾期 · ${_deadline(due, now)}'
          : due.hour >= 18 && DateUtils.isSameDay(due, now)
          ? '今晚 ${_time(due)}'
          : _deadline(due, now);
      final pill = DecoratedBox(
        decoration: BoxDecoration(
          color: late
              ? colors.errorContainer
              : dark
              ? const Color(0xFF4B3023)
              : const Color(0xFFFFF0E5),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Text(
            dueLabel,
            style: theme.textTheme.labelMedium?.copyWith(
              color: late
                  ? colors.onErrorContainer
                  : dark
                  ? const Color(0xFFFFCCA0)
                  : const Color(0xFFA94B19),
            ),
          ),
        ),
      );
      final meta = [
        if (item.priority != TaskPriority.normal) '${item.priority.label}优先级',
        if (item.weekly) '每周',
        if (item.subtasks.isNotEmpty)
          '子任务 ${item.completedSteps}/${item.subtasks.length}',
      ];
      return InkWell(
        onTap: () => _edit(context, store, original: item),
        child: LayoutBuilder(
          builder: (context, space) {
            final stack =
                late ||
                space.maxWidth < MediaQuery.textScalerOf(context).scale(290);
            return ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 62),
              child: Row(
                children: [
                  check,
                  const SizedBox(width: 4),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      child: Column(
                        spacing: 4,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.title,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (meta.isNotEmpty)
                            Text(
                              meta.join(' · '),
                              style: theme.textTheme.bodySmall,
                            ),
                          if (stack) pill,
                        ],
                      ),
                    ),
                  ),
                  if (!stack) ...[const SizedBox(width: 8), pill],
                  const SizedBox(width: 8),
                ],
              ),
            );
          },
        ),
      );
    }
    return ListTile(
      contentPadding: EdgeInsets.zero,
      horizontalTitleGap: 4,
      leading: check,
      title: Text(item.title, maxLines: 3, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            details.join(' · '),
            style: late
                ? TextStyle(color: Theme.of(context).colorScheme.error)
                : null,
          ),
          if (item.course case final TaskCourse course)
            Text(_courseLabel(course, store.settings.schedule)),
        ],
      ),
      onTap: () => _edit(context, store, original: item),
      trailing: PopupMenuButton<int>(
        tooltip: '更多操作',
        itemBuilder: (_) => [
          if (!item.done) ...[
            if (item.weekly)
              const PopupMenuItem<int>(
                enabled: false,
                child: Text('延期将同步调整后续每周截止时间'),
              ),
            const PopupMenuItem(value: 1, child: Text('延期 1 小时')),
            const PopupMenuItem(value: 24, child: Text('延期 1 天')),
            const PopupMenuItem(value: 168, child: Text('延期 1 周')),
          ],
          const PopupMenuItem(value: 0, child: Text('删除待办')),
        ],
        onSelected: (hours) async {
          if (hours == 0) {
            await _change(context, owner, delete: true);
            return;
          }
          final now = store.clock();
          final base = item.due.isAfter(now) ? item.due : now;
          final due = DateTime(
            base.year,
            base.month,
            base.day,
            base.hour + hours,
            base.minute,
          );
          try {
            await store.postpone(owner, item, due);
          } catch (_) {
            if (context.mounted) _message(context, '延期失败，请重新打开待办');
          }
        },
      ),
    );
  }
}
