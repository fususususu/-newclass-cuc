part of 'tasks.dart';

class TaskWeekStats {
  TaskWeekStats(Iterable<TaskItem> tasks, DateTime now)
    : start = DateUtils.addDaysToDate(now, 1 - now.weekday) {
    final end = DateUtils.addDaysToDate(start, 7);
    bool inWeek(DateTime time) => !time.isBefore(start) && time.isBefore(end);
    for (final task in tasks) {
      if (inWeek(task.due)) {
        due++;
        if (task.done) finished++;
        if (!task.done && task.due.isBefore(now)) overdue++;
      }
      if (task.done && inWeek(task.completedAt!)) completed++;
    }
  }

  final DateTime start;
  int due = 0;
  int finished = 0;
  int completed = 0;
  int overdue = 0;
}

typedef _CourseKey = (String, String);
_CourseKey? _key(TaskCourse? course) =>
    course == null ? null : (course.semester, course.series);

class _TaskViews extends StatefulWidget {
  const _TaskViews({super.key, required this.store, required this.items});
  final TaskStore store;
  final List<TaskItem> items;

  @override
  State<_TaskViews> createState() => _TaskViewsState();
}

class _TaskViewsState extends State<_TaskViews> {
  _CourseKey? _course;
  bool _unlinked = false;
  bool _byPriority = false;
  late DateTime _dateSelected = DateUtils.dateOnly(widget.store.clock());

  void _stats(List<TaskItem> tasks, String filter) {
    final stats = TaskWeekStats(tasks, widget.store.clock());
    final end = DateUtils.addDaysToDate(stats.start, 6);
    final owner = widget.store.session;
    showModalBottomSheet<void>(
      sheetAnimationStyle: AnimationStyle.noAnimation,
      context: context,
      showDragHandle: true,
      builder: (context) {
        context.watch<SettingsStore>();
        if (owner != widget.store.session) return const SizedBox.shrink();
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '本周统计 · $filter',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                Text('${_date(stats.start)} — ${_date(end)}'),
                const SizedBox(height: 20),
                Text('本周截止 ${stats.due} 项，已完成 ${stats.finished} 项'),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: stats.due == 0 ? 0 : stats.finished / stats.due,
                ),
                const SizedBox(height: 12),
                Text(
                  '待完成 ${stats.due - stats.finished} 项，其中逾期 ${stats.overdue} 项',
                ),
                const Divider(height: 32),
                Text('本周共完成 ${stats.completed} 项（含其他周截止的待办）'),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final schedule = store.settings.schedule;
    final courses = <_CourseKey, TaskCourse>{
      for (final link
          in widget.items.map((task) => task.course).whereType<TaskCourse>())
        (link.semester, link.series): link,
    };
    final course = courses[_course];
    final label = _unlinked
        ? '未关联课程'
        : course == null
        ? '全部课程'
        : _courseLabel(course, schedule);
    final tasks = widget.items
        .where(
          (task) => _unlinked
              ? task.course == null
              : course == null || _key(task.course) == _course,
        )
        .toList();
    if (_byPriority) {
      tasks.sort((a, b) {
        if (a.done != b.done) return a.done ? 1 : -1;
        final order = b.priority.index.compareTo(a.priority.index);
        if (order != 0) return order;
        return a.done && b.done
            ? b.completedAt!.compareTo(a.completedAt!)
            : a.due.compareTo(b.due);
      });
    }
    final now = store.clock();
    final active = course?.resolve(schedule) == null ? null : course;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            children: [
              Expanded(
                child: PopupMenuButton<int>(
                  tooltip: '筛选课程',
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: -1, child: Text('全部课程')),
                    const PopupMenuItem(value: -2, child: Text('未关联课程')),
                    for (final (i, link) in courses.values.indexed)
                      PopupMenuItem(
                        value: i,
                        child: Text(_filterLabel(link, schedule)),
                      ),
                  ],
                  onSelected: (index) => setState(() {
                    _course = index < 0 ? null : courses.keys.elementAt(index);
                    _unlinked = index == -2;
                  }),
                  child: SizedBox(
                    height: 48,
                    child: Row(
                      children: [
                        const Icon(Icons.filter_list_rounded),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              FilterChip(
                label: const Text('优先级'),
                selected: _byPriority,
                onSelected: (value) => setState(() => _byPriority = value),
              ),
              IconButton(
                tooltip: '本周统计',
                icon: const Icon(Icons.bar_chart_rounded),
                onPressed: () => _stats(tasks, label),
              ),
            ],
          ),
        ),
        Expanded(
          child: TabBarView(
            children: [
              for (final done in [false, true])
                _TaskList(
                  store: store,
                  now: now,
                  done: done,
                  course: active,
                  byPriority: _byPriority,
                  tasks: tasks.where((t) => t.done == done).toList(),
                ),
              _calendar(tasks, now, active),
            ],
          ),
        ),
      ],
    );
  }

  String _filterLabel(TaskCourse link, ScheduleData? schedule) {
    final course = link.resolve(schedule);
    return [
      _courseLabel(link, schedule),
      if (course != null) ...[
        course.teacher,
        if (course.day >= 1 && course.day <= 7) '周${'一二三四五六日'[course.day - 1]}',
        course.periodLabel,
      ],
    ].where((part) => part.isNotEmpty).join(' · ');
  }

  Widget _calendar(List<TaskItem> tasks, DateTime now, TaskCourse? course) {
    final selected = _dateSelected;
    final first = DateTime(selected.year, selected.month);
    final days = DateUtils.getDaysInMonth(first.year, first.month);
    final offset = first.weekday - 1;
    final entries = <int, List<TaskItem>>{};
    for (final task in tasks) {
      if (DateUtils.isSameMonth(task.due, first)) {
        (entries[task.due.day] ??= []).add(task);
      }
    }
    final items = entries[selected.day] ?? const <TaskItem>[];
    final colors = Theme.of(context).colorScheme;
    void select(DateTime day) => setState(() => _dateSelected = day);
    Widget dayCell(int day) {
      if (day < 1 || day > days) return const SizedBox.shrink();
      final date = DateTime(first.year, first.month, day);
      final active = day == selected.day;
      final list = entries[day];
      final pending = list?.where((t) => !t.done).length ?? 0;
      final today = DateUtils.isSameDay(date, now);
      final marker = pending > 0 ? colors.primary : colors.outline;
      return Semantics(
        label: '${_date(date)}，${list?.length ?? 0} 项，待完成 $pending 项',
        selected: active,
        button: true,
        child: InkWell(
          onTap: () => select(date),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: today ? Border.all(color: colors.primary) : null,
              color: active ? colors.primaryContainer : null,
            ),
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Column(
              children: [
                Text(
                  '$day',
                  style: TextStyle(
                    color: active ? colors.onPrimaryContainer : null,
                  ),
                ),
                const SizedBox(height: 3),
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: list == null ? null : marker,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 32),
      itemCount: 1 + items.length,
      itemBuilder: (context, index) {
        if (index > 0) {
          return Card(
            child: _TaskRow(
              store: widget.store,
              item: items[index - 1],
              now: now,
            ),
          );
        }
        return Column(
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: '上个月',
                  icon: const Icon(Icons.chevron_left),
                  onPressed: first == DateTime(1900)
                      ? null
                      : () => select(DateUtils.addMonthsToMonthDate(first, -1)),
                ),
                Expanded(
                  child: Text(
                    DateFormat('yyyy年M月').format(first),
                    textAlign: TextAlign.center,
                  ),
                ),
                IconButton(
                  tooltip: '下个月',
                  icon: const Icon(Icons.chevron_right),
                  onPressed: first == DateTime(9999, 12)
                      ? null
                      : () => select(DateUtils.addMonthsToMonthDate(first, 1)),
                ),
                TextButton(
                  onPressed: () => select(DateUtils.dateOnly(now)),
                  child: const Text('今天'),
                ),
              ],
            ),
            Table(
              children: [
                TableRow(
                  children: [
                    for (final label in '一二三四五六日'.split(''))
                      Center(child: Text(label)),
                  ],
                ),
                for (var row = 0; row < days + offset; row += 7)
                  TableRow(
                    children: [
                      for (var col = 0; col < 7; col++)
                        dayCell(row + col - offset + 1),
                    ],
                  ),
              ],
            ),
            const Divider(),
            SectionLabel(
              text: '${selected.month}月${selected.day}日截止 · ${items.length} 项',
              trailing: IconButton(
                tooltip: '在选中日期添加待办',
                icon: const Icon(Icons.add_rounded),
                onPressed: () =>
                    _edit(context, widget.store, day: selected, course: course),
              ),
            ),
            if (items.isEmpty) const Text('当天没有截止事项'),
          ],
        );
      },
    );
  }
}
