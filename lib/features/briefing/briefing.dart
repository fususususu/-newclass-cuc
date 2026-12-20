import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/schedule_data.dart';
import '../../core/schedule/today_agenda.dart';
import '../../core/storage/settings_store.dart';
import '../calendar/campus_calendar.dart';
import '../tasks/task_store.dart';
import '../weather/campus_weather.dart';
import '../weather/weather_advice.dart';
import '../weather/weather_service.dart';

class BriefingCard extends StatefulWidget {
  const BriefingCard({super.key, required this.now, required this.active});

  final DateTime now;
  final bool active;

  @override
  State<BriefingCard> createState() => _BriefingCardState();
}

class _BriefingCardState extends State<BriefingCard>
    with WidgetsBindingObserver {
  final _weather = WeatherService.shared;
  bool? _preview;
  bool _visible = true;
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = ModalRoute.isCurrentOf(context) ?? true;
    _sync();
  }

  @override
  void didUpdateWidget(BriefingCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!DateUtils.isSameDay(oldWidget.now, widget.now) ||
        (oldWidget.now.hour < 18) != (widget.now.hour < 18)) {
      _preview = null;
    }
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _sync();

  bool get _active {
    final state = WidgetsBinding.instance.lifecycleState;
    return widget.active &&
        _visible &&
        (state == null || state == AppLifecycleState.resumed);
  }

  void _sync() {
    _weather.setActive(this, _active);
    if (!_active || _scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted && _active) unawaited(_weather.update(widget.now));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _weather.setActive(this, false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsStore>();
    final tasks = TaskStore.of(settings);
    if (settings.isConfigured && !tasks.ready) unawaited(tasks.ensureLoaded());
    final now = widget.now;
    final tomorrow = _preview ?? now.hour >= 18;
    final target = DateUtils.addDaysToDate(now, tomorrow ? 1 : 0);
    final label = tomorrow ? '明日' : '今日';
    final schedule = settings.schedule;
    final agenda = schedule == null
        ? null
        : TodayAgenda(
            schedule: schedule,
            semesterStart:
                settings.semesterStart ?? SemesterCalendar.mondayOf(now),
            now: now,
          );
    final lessons = tomorrow ? agenda?.tomorrow : agenda?.today;
    final balance = settings.balance;
    final updated = balance?.fetchedAt.toLocal();
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    Widget line(IconData icon, String text) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: colors.primary),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
        ],
      ),
    );
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
        child: ListenableBuilder(
          listenable: Listenable.merge([tasks, campusCalendar, _weather]),
          builder: (context, _) {
            final event = campusCalendar.events(target).firstOrNull;
            final weather = briefingWeather(
              _weather.forecastAt(now),
              now,
              tomorrow: tomorrow,
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text('每日简报', style: theme.textTheme.titleMedium),
                    ),
                    Flexible(
                      child: TextButton(
                        onPressed: () => setState(() => _preview = !tomorrow),
                        child: Text(tomorrow ? '查看今日' : '查看明日'),
                      ),
                    ),
                  ],
                ),
                Text(
                  '$label · ${target.month}月${target.day}日 周${'一二三四五六日'[target.weekday - 1]}',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: colors.primary,
                  ),
                ),
                line(Icons.school_outlined, _courses(lessons)),
                line(
                  Icons.wb_cloudy_outlined,
                  weather ?? (_weather.busy ? '正在更新天气…' : '暂无有效天气预报'),
                ),
                if (settings.isConfigured)
                  line(Icons.task_alt_rounded, _deadlines(tasks, now, target)),
                if (event != null)
                  line(
                    Icons.event_outlined,
                    '${event.label} · ${event.status(now)}',
                  ),
                if (balance != null &&
                    updated != null &&
                    double.tryParse(balance.displayDegree)?.isFinite == true)
                  line(
                    Icons.bolt_rounded,
                    '电量缓存 ${balance.displayDegree} 度 · ${updated.month}/${updated.day} ${weatherTime(updated)} 查询，读数可能延迟',
                  ),
                if (weather != null)
                  const Align(
                    alignment: Alignment.centerRight,
                    child: WeatherSourceLink(),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

String _courses(List<AgendaLesson>? lessons) {
  if (lessons == null) return '课表未同步';
  if (lessons.isEmpty) return '全天无课';
  final first = lessons.first;
  final start = first.time?.start;
  final time = start == null
      ? '第${first.course.startSection}节'
      : '${(start ~/ 60).toString().padLeft(2, '0')}:${(start % 60).toString().padLeft(2, '0')}';
  return [
    '${lessons.length} 节课 · 首课 $time',
    first.course.name,
    first.course.room,
  ].where((part) => part.isNotEmpty).join(' ');
}

String _deadlines(TaskStore tasks, DateTime now, DateTime target) {
  if (!tasks.ready) return '正在读取待办…';
  if (tasks.failed) return '暂时无法读取待办';
  final end = DateUtils.addDaysToDate(target, 1);
  final open = tasks.items.where(
    (task) => !task.done && task.due.isBefore(end),
  );
  final due = open.where((task) => task.due.isAfter(now));
  final late = open.length - due.length;
  final next = due.firstOrNull;
  if (open.isEmpty) return '暂无到期待办';
  return [
    if (late > 0) '$late 项已逾期',
    if (next != null)
      '${due.length} 项待办 · ${next.title} ${DateUtils.isSameDay(now, next.due) ? '今天' : '明天'} ${weatherTime(next.due)} 截止',
  ].join('，');
}
