import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:provider/provider.dart';

import '../../core/storage/settings_store.dart';
import '../../core/ui/app_ui.dart';
import '../../core/widgets/planner_bridge.dart';
import 'calendar_data.dart';
import 'calendar_store.dart';

final _calendar = CalendarStore();
CalendarStore get campusCalendar => _calendar;
Future<void> reloadCalendarAfterRestore() => _calendar.reloadCustom();

Future<void> refreshCalendar() => _calendar.refresh();
bool isVacation(DateTime date) => _calendar.vacation(date);
({DateTime start, DateTime end, int weeks})? schoolTerm(String semester) =>
    _calendar.term(semester);

String _weekend(DateTime now) {
  final days = DateTime.saturday - now.toLocal().weekday;
  return days <= 0 ? '正在周末' : '距周末 $days 天';
}

String _range(DateTime start, DateTime end) {
  final first = '${start.year}年${start.month}月${start.day}日';
  if (start == end) return first;
  final year = start.year == end.year ? '' : '${end.year}年';
  return '$first – $year${end.month}月${end.day}日';
}

class CalendarCard extends StatelessWidget {
  const CalendarCard({super.key, required this.now});
  final DateTime now;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _calendar,
    builder: (context, _) {
      final theme = Theme.of(context);
      final events = _calendar.events(now);
      final personal = events
          .where((e) => e.kind == EventKind.custom)
          .firstOrNull;
      final school = events
          .where((e) => e.kind != EventKind.custom)
          .firstOrNull;
      final vacation = events
          .where((e) => e.kind == EventKind.vacation)
          .firstOrNull;
      final summary = <CalendarEvent>{?personal, ?school, ?vacation};
      return Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(builder: (_) => const CalendarPage()),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.event_available_outlined,
                      size: 20,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text('校历倒计时', style: theme.textTheme.titleMedium),
                    ),
                    Flexible(
                      child: Text(
                        _weekend(now),
                        style: theme.textTheme.labelLarge,
                      ),
                    ),
                    const Icon(Icons.chevron_right),
                  ],
                ),
                if (summary.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text('暂无后续校历，点此添加倒计时'),
                  ),
                for (final e in summary)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            e.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            e.status(now),
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class CalendarPage extends StatefulWidget {
  const CalendarPage({super.key});
  @override
  State<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends State<CalendarPage> {
  bool _busy = false;
  // 分组结果 memoize：store 版本或日期不变时 build 不重算。
  int _memoRevision = -1;
  DateTime? _memoDay;
  Map<EventKind, List<CalendarEvent>> _grouped = const {};
  List<CalendarEvent> _past = const [];
  CalendarEvent? _vacation;
  CalendarEvent? _opening;

  void _memoize(DateTime today) {
    if (_memoRevision == _calendar.revision && _memoDay == today) return;
    _memoRevision = _calendar.revision;
    _memoDay = today;
    final all = _calendar.events(today, includePast: true);
    final grouped = <EventKind, List<CalendarEvent>>{};
    final past = <CalendarEvent>[];
    for (final e in all) {
      if (e.end.isBefore(today)) {
        past.add(e);
      } else {
        grouped.putIfAbsent(e.kind, () => []).add(e);
      }
    }
    _grouped = grouped;
    _past = past.reversed.toList();
    _vacation = grouped[EventKind.vacation]
        ?.where((e) => e.active(today))
        .firstOrNull;
    _opening = grouped[EventKind.opening]?.firstOrNull;
  }

  @override
  void initState() {
    super.initState();
    unawaited(
      _calendar.load().then((_) async {
        if (await _calendar.shouldAutoRefresh()) {
          await _calendar.refresh(force: true);
        }
      }),
    );
  }

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _refresh() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _calendar.refresh(force: true);
      final termStart = _calendar.official?.termStart;
      if (termStart != null && mounted) {
        await context.read<SettingsStore>().applyOfficialTermStart(termStart);
      }
      _notice(_calendar.official != null ? '已从协和官网更新校历' : '官网暂未更新到，继续使用本地校历');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit([CalendarEvent? original]) async {
    final result = await showDialog<({CalendarEvent? event})>(
      animationStyle: AnimationStyle.noAnimation,
      context: context,
      builder: (_) => _EventDialog(original: original),
    );
    if (result == null) return;
    try {
      await _calendar.save(original: original, replacement: result.event);
      _notice(result.event == null ? '已删除倒计时' : '已保存倒计时');
    } catch (_) {
      _notice('倒计时保存失败，请重试');
    }
  }

  Future<void> _pin() async {
    try {
      await _calendar.load();
      if (await pinPlanner(tasks: false)) return;
    } catch (_) {
      // Some launchers only support manual placement.
    }
    _notice('请长按桌面，在小组件中添加倒计时');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('校历倒计时'),
      actions: [
        IconButton(
          tooltip: '添加桌面组件',
          onPressed: _pin,
          icon: const Icon(Icons.widgets_outlined),
        ),
        IconButton(
          tooltip: '更新校历',
          onPressed: _busy ? null : _refresh,
          icon: _busy
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.refresh),
        ),
      ],
    ),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: _edit,
      icon: const Icon(Icons.add),
      label: const Text('添加倒计时'),
    ),
    body: SafeArea(
      child: ListenableBuilder(
        listenable: _calendar,
        builder: (context, _) {
          final now = DateTime.now();
          final today = localDay(now);
          _memoize(today);
          final past = _past;
          final theme = Theme.of(context);
          // years 为空时（理论上不应发生）页面只展示自定义倒计时。
          final year =
              _calendar.years.values
                  .where((year) => !today.isBefore(DateTime(year.year, 9)))
                  .lastOrNull ??
              _calendar.years.values.firstOrNull;
          final term = (year?.terms ?? const <SchoolTerm>[])
              .where((t) => !today.isBefore(t.start) && !today.isAfter(t.end))
              .firstOrNull;
          final vacation = _vacation;
          final opening = _opening;
          final week = term == null
              ? null
              : daysBetween(term.start, today) ~/ 7 + 1;
          final heading = term != null
              ? '第 $week 周 · 共 ${term.weeks} 周'
              : vacation?.label ?? '校历安排';
          final progress = term != null
              ? (daysBetween(term.start, today) + 1) /
                    (daysBetween(term.start, term.end) + 1)
              : vacation != null
              ? (daysBetween(vacation.date, today) + 1) / vacation.duration
              : null;
          return RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              scrollCacheExtent: const ScrollCacheExtent.pixels(300),
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 104),
              children: [
                Card(
                  color: theme.colorScheme.primaryContainer,
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '${year == null ? '校历安排' : '${year.year}–${year.year + 1} 学年'}  ·  ${_weekend(now)}',
                        ),
                        const SizedBox(height: 8),
                        Text(heading, style: theme.textTheme.headlineSmall),
                        if (progress != null) ...[
                          const SizedBox(height: 12),
                          LinearProgressIndicator(
                            value: progress,
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ],
                        const SizedBox(height: 12),
                        Text(
                          opening == null
                              ? '后续开学时间未公布'
                              : '开学 · ${opening.label}  ${opening.status(today)}',
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                for (final (label, kinds) in [
                  ('我的倒计时', {EventKind.custom}),
                  ('寒暑假', {EventKind.vacation}),
                  ('节假日', {EventKind.holiday}),
                  ('报到与上课', {EventKind.registration, EventKind.opening}),
                  ('调休补课', {EventKind.makeup}),
                ]) ...[
                  SectionLabel(text: label),
                  const SizedBox(height: 6),
                  if (kinds.any((k) => _grouped[k]?.isNotEmpty ?? false))
                    Card(
                      margin: EdgeInsets.zero,
                      child: Column(
                        children: [
                          for (final kind in kinds)
                            for (final e in _grouped[kind] ?? const [])
                              _tile(e, today),
                        ],
                      ),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        kinds.contains(EventKind.custom)
                            ? '可添加生日、社团活动等重要日期'
                            : kinds.contains(EventKind.makeup)
                            ? '校历未列出后续调休补课日期'
                            : '暂无后续安排',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  const SizedBox(height: 16),
                ],
                ExpansionTile(
                  expansionAnimationStyle: AnimationStyle.noAnimation,
                  title: const Text('学期起止日期'),
                  children: [
                    for (final y in _calendar.years.values.toList().reversed)
                      for (final (i, t) in y.terms.indexed)
                        ListTile(
                          title: Text(
                            '${y.year}–${y.year + 1} 第${i == 0 ? '一' : '二'}学期 · ${t.weeks} 周',
                          ),
                          subtitle: Text(_range(t.start, t.end)),
                        ),
                  ],
                ),
                if (past.isNotEmpty)
                  ExpansionTile(
                    expansionAnimationStyle: AnimationStyle.noAnimation,
                    title: Text('已结束 (${past.length})'),
                    children: [for (final e in past) _tile(e, today)],
                  ),
                const SizedBox(height: 16),
                Text(
                  '${_calendar.sourceLabel}\n官网入口：https://cuc.fjnu.edu.cn/jw/\n节假日和调休安排以学院通知为准。',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          );
        },
      ),
    ),
  );

  Widget _tile(CalendarEvent e, DateTime today) {
    final editable = e.kind == EventKind.custom;
    return ListTile(
      onTap: editable ? () => _edit(e) : null,
      title: Text(e.label),
      subtitle: Text('${_range(e.date, e.end)}\n${e.status(today)}'),
      isThreeLine: true,
      trailing: editable ? const Icon(Icons.edit_outlined) : null,
    );
  }
}

class _EventDialog extends StatefulWidget {
  const _EventDialog({this.original});
  final CalendarEvent? original;
  @override
  State<_EventDialog> createState() => _EventDialogState();
}

class _EventDialogState extends State<_EventDialog> {
  late final _name = TextEditingController(text: widget.original?.title);
  late DateTime _date = widget.original?.date ?? localDay(DateTime.now());
  late DateTime _end = widget.original?.end ?? _date;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _choose(bool end) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: end ? _end : _date,
      firstDate: end ? _date : DateTime(1900),
      lastDate: DateTime(2200, 12, 31),
    );
    if (!mounted || picked == null) return;
    setState(() {
      if (end || _date == _end || _end.isBefore(picked)) _end = picked;
      if (!end) _date = picked;
    });
  }

  void _save() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请输入名称');
      return;
    }
    Navigator.pop(context, (
      event: CalendarEvent(EventKind.custom, name, _date, end: _end),
    ));
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      animationStyle: AnimationStyle.noAnimation,
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这个倒计时？'),
        content: Text(widget.original!.title),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) Navigator.pop(context, (event: null));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(widget.original == null ? '添加倒计时' : '编辑倒计时'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _name,
          maxLength: 40,
          decoration: InputDecoration(labelText: '名称', errorText: _error),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('开始日期'),
          subtitle: Text(dateKey(_date)),
          onTap: () => _choose(false),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('结束日期'),
          subtitle: Text(dateKey(_end)),
          onTap: () => _choose(true),
        ),
      ],
    ),
    actions: [
      if (widget.original != null)
        TextButton(onPressed: _delete, child: const Text('删除')),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: _save, child: const Text('保存')),
    ],
  );
}
