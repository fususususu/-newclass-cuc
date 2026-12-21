import 'dart:async';
import 'dart:math' as math;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/course.dart';
import '../../core/models/schedule_data.dart';
import '../../core/schedule/schedule_preferences.dart';
import '../../core/schedule/study_insights.dart';
import '../../core/schedule/today_agenda.dart';
import '../../core/storage/settings_store.dart';
import '../../core/ui/app_ui.dart';
import '../../core/ui/clocktower_art.dart';
import '../../data/captcha_ocr.dart';
import '../../data/schedule_api.dart';
import '../../data/schedule_service.dart';
import '../../data/pickup_history.dart';
import '../briefing/briefing.dart';
import '../calendar/campus_calendar.dart';
import '../campus/campus_map.dart';
import '../campus/campus_places.dart';
import '../search/global_search.dart';
import '../tasks/tasks.dart';
import '../weather/campus_weather.dart';
import 'campus_cat.dart';
import 'cat_profile.dart';
import 'home_layout.dart';
import 'schedule_preferences.dart' show pickScheduleDate;
import 'captcha_sheet.dart';
import 'schedule_sync_review.dart';
import 'schedule_layout.dart'
    show dragScheduleCourse, ScheduleRows, scheduleCourseAccent;
import 'schedule_tools.dart';

part 'week_grid.dart';
part 'day_agenda.dart';
part 'course_sheets.dart';

double scheduleCourseLeft({
  required int day,
  required double dayWidth,
  required int column,
  required int columns,
}) => (day - 1) * dayWidth + column * (dayWidth / columns) + 2;

class ScheduleScreen extends StatefulWidget {
  const ScheduleScreen({
    super.key,
    this.showToday = false,
    this.active = true,
    this.onPickup,
    this.now = DateTime.now,
  });

  final bool showToday;
  final bool active;
  final VoidCallback? onPickup;
  final DateTime Function() now;

  @override
  State<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends State<ScheduleScreen>
    with WidgetsBindingObserver {
  late final SettingsStore _store;
  late final ScheduleService _scheduleService;
  Timer? _clock;
  late DateTime _previous;
  int _week = 1;
  DateTime? _selectedDate;
  bool _syncing = false;
  String _syncStage = '正在同步课表…';
  bool get _showToday => widget.showToday;

  DateTime? _lastStart;
  ScheduleData? _lastSchedule;

  // IndexedStack 会同时构建所有子页；未访问过的今日/周视图先不构建，
  // 冷启动只付当前页的布局成本，切换过一次后保持常驻。
  bool _visitedToday = false;
  bool _visitedWeek = false;

  // 每分钟时钟 tick 只需刷新今日页；缓存周视图 widget 与派生数据，
  // 输入未变时整棵隐藏子树跳过 rebuild。
  (ScheduleData?, int)? _weekCoursesKey;
  List<Course> _weekCoursesCache = const [];
  (ScheduleData?, DateTime?, DateTime)? _agendaKey;
  TodayAgenda? _agendaCache;
  Object? _weekGridKey;
  Widget? _weekGridCache;

  @override
  void initState() {
    super.initState();
    _store = context.read<SettingsStore>();
    _scheduleService = context.read<ScheduleService>();
    _previous = widget.now();
    _week = _store.currentWeek(_previous);
    _lastStart = _store.semesterStart;
    _lastSchedule = _store.schedule;
    _store.addListener(_onStoreChanged);
    WidgetsBinding.instance.addObserver(this);
    _scheduleTick(_previous);
  }

  void _scheduleTick(DateTime now) {
    _clock?.cancel();
    final elapsed = Duration(
      seconds: now.second,
      milliseconds: now.millisecond,
    );
    _clock = Timer(const Duration(minutes: 1) - elapsed, _refreshClock);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshClock();
    } else if (state == AppLifecycleState.paused) {
      _clock?.cancel();
    }
  }

  void _refreshClock() {
    final now = widget.now();
    _scheduleTick(now);
    if (_showToday || !DateUtils.isSameDay(_previous, now)) {
      setState(() {
        if (_week == _store.currentWeek(_previous)) {
          _week = _store.currentWeek(now);
        }
      });
    }
    _previous = now;
  }

  void _onStoreChanged() {
    if (!mounted) return;
    if (_lastStart == _store.semesterStart &&
        _lastSchedule == _store.schedule) {
      return;
    }
    // A silent refresh can finish after resume while browsing another week.
    final keepSelection =
        !_syncing &&
        _lastSchedule != null &&
        _lastSchedule!.semester == _store.schedule?.semester &&
        _lastStart == _store.semesterStart &&
        _week <= _store.maxWeek &&
        _week != _store.currentWeek(_previous);
    setState(() {
      _lastStart = _store.semesterStart;
      _lastSchedule = _store.schedule;
      _previous = widget.now();
      if (!keepSelection) {
        _week = _store.currentWeek(_previous);
        if (_selectedDate != null &&
            SemesterCalendar.mondayOf(_selectedDate!) !=
                _weekStart(_previous)) {
          _selectedDate = null;
        }
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _store.removeListener(_onStoreChanged);
    _clock?.cancel();
    super.dispose();
  }

  List<ScheduleSlot> get _slots {
    final slots = _store.schedule?.slots ?? const <ScheduleSlot>[];
    return slots.isEmpty ? ScheduleSlot.fallback : slots;
  }

  List<Course> get _weekCourses {
    final key = (_store.schedule, _week);
    if (_weekCoursesKey != key) {
      _weekCoursesKey = key;
      _weekCoursesCache =
          _store.schedule?.coursesFor(week: _week) ?? const <Course>[];
    }
    return _weekCoursesCache;
  }

  TodayAgenda? _agenda(DateTime now) {
    final schedule = _store.schedule;
    if (schedule == null) return null;
    // agenda 内容只随分钟变化；同一分钟内复用，避免每次 build 重算。
    final minute = DateTime(now.year, now.month, now.day, now.hour, now.minute);
    final key = (schedule, _store.semesterStart, minute);
    if (_agendaKey != key) {
      _agendaKey = key;
      _agendaCache = TodayAgenda(
        schedule: schedule,
        semesterStart: _store.semesterStart ?? SemesterCalendar.mondayOf(now),
        now: now,
      );
    }
    return _agendaCache;
  }

  DateTime _weekStart(DateTime now) {
    final start = _store.semesterStart;
    if (_store.schedule == null || start == null) {
      final monday = SemesterCalendar.mondayOf(now);
      return monday.add(Duration(days: (_week - 1) * 7));
    }
    return SemesterCalendar.startOfWeek(start, _week);
  }

  Future<void> _sync() async {
    if (_syncing) return;
    final stopwatch = Stopwatch()..start();
    setState(() {
      _syncing = true;
      _syncStage = '连接教务…';
    });
    void stage(String text) {
      if (mounted) setState(() => _syncStage = text);
    }

    var begun = false;
    var succeeded = false;
    var cancelled = false;
    final revision = _store.revision;
    try {
      if (await _scheduleService.joinDailySync((review) async {
        if (!mounted || revision != _store.revision) return false;
        return await reviewSchedule(context, review) && mounted;
      })) {
        if (_store.revision == revision) _snack('课表已同步');
        return;
      }
      if (!mounted || _store.revision != revision) return;
      await _scheduleService.begin();
      begun = true;
      try {
        stage('拉取课表…');
        var data = await _scheduleService.trySilentSync();
        const limit = ScheduleService.maxCaptchaAttempts;
        String? notice;
        for (var attempt = 0; data == null && attempt < limit; attempt++) {
          if (!mounted || revision != _store.revision) return;
          stage('连接教务，获取验证码…');
          final challenge = await _scheduleService.fetchCaptcha();
          if (!mounted || revision != _store.revision) return;
          final automatic = CaptchaOcr.isSupported && attempt < limit - 1;
          final answer = automatic
              ? await CaptchaOcr.solve(challenge.imageBytes)
              : await showCaptchaSheet(context, challenge, notice: notice);
          if (answer == null) {
            if (automatic) continue;
            cancelled = true;
            return;
          }
          stage('登录并拉取课表…');
          try {
            data = await _scheduleService.loginAndSync(
              challenge: challenge,
              answer: answer,
            );
          } on CaptchaRejectedException {
            notice = '验证码错误，请重新输入';
          }
        }
        if (data == null) throw const LoginException('验证码多次错误，请稍后再试');
      } on ScheduleReviewRequired catch (review) {
        cancelled = true;
        if (!mounted ||
            revision != _store.revision ||
            !await reviewSchedule(context, review)) {
          return;
        }
        if (!mounted || revision != _store.revision) return;
        await _scheduleService.confirm(review);
      }
      succeeded = true;
      _snack('课表已同步（${stopwatch.elapsed.inSeconds} 秒）');
    } on SchedulePausedException catch (error) {
      cancelled = true;
      _snack(error.message);
    } on ScheduleException catch (error) {
      _snack(error.message);
    } on StateError {
      _snack('账号或课表已变化，请重新同步');
    } catch (_) {
      _snack('同步失败：教务在校园内网，请连校园网或 VPN 后重试；已同步课表可离线查看');
    } finally {
      if (begun) {
        try {
          if (!succeeded && !cancelled && _store.revision == revision) {
            await _scheduleService.reportFailure();
          }
        } catch (_) {}
        try {
          await _scheduleService.end();
        } catch (_) {}
      }
      if (mounted) setState(() => _syncing = false);
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  void _shiftWeek(int delta) {
    final max = _store.maxWeek;
    final next = (_week + delta).clamp(1, max);
    if (next != _week) {
      setState(() {
        _week = next;
        _selectedDate = null;
      });
    }
  }

  Future<void> _pickWeek() async {
    final selected = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      sheetAnimationStyle: _sheetMotion(context),
      builder: (_) => _WeekPicker(
        week: _week,
        currentWeek: () => _store.currentWeek(widget.now()),
        count: _store.maxWeek,
      ),
    );
    if (mounted && selected != null) {
      setState(() {
        _week = selected.clamp(1, _store.maxWeek);
        _selectedDate = null;
      });
    }
  }

  Future<void> _pickDate() async {
    final start = _store.semesterStart;
    if (start == null) return;
    final now = widget.now();
    final monday = _weekStart(now);
    final initial =
        _selectedDate ??
        (SemesterCalendar.mondayOf(now) == monday ? now : monday);
    final date = await pickScheduleDate(
      context,
      start,
      _store.maxWeek,
      initial,
    );
    if (mounted && date != null && start == _store.semesterStart) {
      setState(() {
        _week = SemesterCalendar.weekForDate(
          date,
          start,
        ).clamp(1, _store.maxWeek);
        _selectedDate = date;
      });
    }
  }

  Future<void> _undo() async {
    try {
      await _store.undoScheduleEdit();
    } catch (_) {
      _snack('撤销失败，请重新打开课表');
    }
  }

  void _showCourse(Course course, int week) =>
      showCourseDetails(context, course, week);

  Widget _refreshable(Widget child) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return RefreshIndicator.noSpinner(onRefresh: _sync, child: child);
    }
    return RefreshIndicator(
      onRefresh: _sync,
      semanticsLabel: '下拉同步课表',
      child: child,
    );
  }

  /// 周视图 widget 缓存：输入（周/选中日/节次/课程/日期）未变时返回
  /// 同一 widget 实例，隐藏状态下分钟 tick 与同步状态刷新都不重建网格。
  /// 主题与课表偏好变化仍经 InheritedWidget/select 正常下发。
  Widget _cachedWeekGrid(DateTime first, DateTime now) {
    final courses = _weekCourses;
    final key = (
      first,
      _week,
      _selectedDate,
      _slots,
      courses,
      DateUtils.dateOnly(now),
    );
    if (_weekGridKey != key || _weekGridCache == null) {
      _weekGridKey = key;
      final week = _week;
      _weekGridCache = _WeekGrid(
        start: first,
        week: week,
        selectedDate: _selectedDate,
        slots: _slots,
        courses: courses,
        onOpen: (course) => _showCourse(course, week),
        now: now,
      );
    }
    return _weekGridCache!;
  }

  Widget _emptySchedule(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            IconBadge(
              icon: Icons.event_note_rounded,
              size: 46,
              radius: 17,
              color: colors.onTertiaryContainer,
              background: colors.tertiaryContainer,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_syncing)
                    LoadingPlaceholder(label: _syncStage)
                  else ...[
                    Text('尚未同步课表', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text(
                      '教务在校园内网：连校园网（或校园 VPN）后同步，同步后可离线查看。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 8),
                    FilledButton.tonal(
                      onPressed: _sync,
                      child: const Text('同步课表'),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = widget.now();
    final current = _store.currentWeek(now);
    final schedule = _store.schedule;
    final agenda = _agenda(now);
    if (_showToday) {
      _visitedToday = true;
    } else {
      _visitedWeek = true;
    }
    final colors = Theme.of(context).colorScheme;
    final hasData = schedule != null;
    final first = _weekStart(now);
    final date = DateFormat('M月d日');
    final sync = _syncing
        ? SizedBox.square(
            dimension: 48,
            child: Center(
              child: MediaQuery.disableAnimationsOf(context)
                  ? const Icon(Icons.hourglass_top, semanticLabel: '正在同步课表')
                  : const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        semanticsLabel: '正在同步课表',
                      ),
                    ),
            ),
          )
        : IconButton(
            tooltip: '同步课表',
            onPressed: _sync,
            icon: const Icon(Icons.sync_rounded, size: 22),
          );
    final day = _selectedDate?.weekday ?? now.weekday;
    final tools = ScheduleTools(
      week: _showToday ? current : _week,
      day: _showToday ? now.weekday : day,
    );
    return SafeArea(
      bottom: false,
      child: _ScheduleFrame(
        header: _showToday
            ? _TodayHeader(
                now: now,
                agenda: agenda,
                active: widget.active,
                sync: sync,
                tools: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: '全局搜索',
                      icon: const Icon(Icons.search_rounded),
                      onPressed: () => showGlobalSearch(context),
                    ),
                    tools,
                  ],
                ),
              )
            : Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 14, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (hasData)
                          TextButton.icon(
                            onPressed: _pickWeek,
                            iconAlignment: IconAlignment.end,
                            icon: const Icon(
                              Icons.expand_more_rounded,
                              size: 24,
                            ),
                            label: Text('第 $_week 周'),
                            style: TextButton.styleFrom(
                              padding: EdgeInsets.zero,
                              textStyle: Theme.of(context)
                                  .textTheme
                                  .headlineSmall,
                              foregroundColor: colors.onSurface,
                            ),
                          )
                        else
                          Text(
                            '我的课表',
                            style: Theme.of(context).textTheme.headlineSmall,
                          ),
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (_store.canUndoScheduleEdit)
                              IconButton(
                                tooltip: '撤销上次修改',
                                onPressed: _undo,
                                icon: const Icon(Icons.undo_rounded),
                              ),
                            sync,
                            _HeaderAction(
                              child: IconButton(
                                tooltip: '添加课程',
                                icon: const Icon(Icons.add_rounded),
                                onPressed: () => openScheduleEditor(
                                  context,
                                  week: _week,
                                  day: day,
                                ),
                              ),
                            ),
                            _HeaderAction(child: tools),
                          ],
                        ),
                      ],
                    ),
                    if (hasData)
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Tooltip(
                            message: '按日期浏览',
                            child: TextButton(
                              onPressed: _pickDate,
                              style: TextButton.styleFrom(
                                padding: EdgeInsets.zero,
                                foregroundColor: colors.onSurfaceVariant,
                                textStyle: Theme.of(context)
                                    .textTheme
                                    .bodyMedium,
                              ),
                              child: Text(
                                '${date.format(first)} – ${date.format(first.add(const Duration(days: 6)))}',
                              ),
                            ),
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: '上一周',
                                onPressed: _week > 1
                                    ? () => _shiftWeek(-1)
                                    : null,
                                icon: const Icon(Icons.chevron_left_rounded),
                              ),
                              IconButton(
                                tooltip: '下一周',
                                onPressed: _week < _store.maxWeek
                                    ? () => _shiftWeek(1)
                                    : null,
                                icon: const Icon(Icons.chevron_right_rounded),
                              ),
                            ],
                          ),
                        ],
                      ),
                  ],
                ),
              ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (schedule != null &&
                syncStatusLabel(schedule.fetchedAt, now) != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                child: Row(
                  children: [
                    Icon(
                      Icons.cloud_done_outlined,
                      size: 14,
                      color: colors.onSurfaceVariant,
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        syncStatusLabel(schedule.fetchedAt, now)!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: colors.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: _refreshable(
                IndexedStack(
                  index: _showToday ? 0 : 1,
                  sizing: StackFit.expand,
                  children: [
                    if (_visitedToday)
                      _DayAgenda(
                        key: ValueKey(DateUtils.dateOnly(now)),
                        agenda: agenda,
                        active: _showToday && widget.active,
                        now: now,
                        onPickup: widget.onPickup,
                        empty: agenda == null ? _emptySchedule(context) : null,
                        onOpen: _showCourse,
                      )
                    else
                      const SizedBox.expand(),
                    if (!_visitedWeek)
                      const SizedBox.expand()
                    else if (agenda == null)
                      SingleChildScrollView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(20),
                        child: _emptySchedule(context),
                      )
                    else
                      _cachedWeekGrid(first, now),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeaderAction extends StatelessWidget {
  const _HeaderAction({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    alignment: Alignment.center,
    children: [
      CircleAvatar(
        radius: 19,
        backgroundColor: Theme.of(context).colorScheme.surfaceContainerLowest,
      ),
      child,
    ],
  );
}

class _ScheduleFrame extends StatelessWidget {
  const _ScheduleFrame({required this.header, required this.child});
  final Widget header;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: bounds.maxHeight * .48),
          child: SingleChildScrollView(
            key: ValueKey(header.runtimeType),
            primary: false,
            child: header,
          ),
        ),
        Expanded(child: child),
      ],
    ),
  );
}

const _days = ['一', '二', '三', '四', '五', '六', '日'];

// Keep a course's ink and paper colours consistent across both views and its sheet.
({Color paper, Color ink}) _courseColors(BuildContext context, Course course) =>
    scheduleCourseColors(
      course,
      dark: Theme.of(context).brightness == Brightness.dark,
    );
