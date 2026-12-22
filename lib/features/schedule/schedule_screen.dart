import 'dart:async';
import 'dart:math' as math;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/course.dart';
import '../../core/models/schedule_data.dart';
import '../../core/schedule/schedule_preferences.dart';
import '../../core/schedule/sync_deadline.dart';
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
  int _syncElapsedSeconds = 0;
  Timer? _syncTicker;
  Completer<void>? _syncCancel;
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
    _syncTicker?.cancel();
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

  void _cancelSync() {
    final cancel = _syncCancel;
    if (cancel != null && !cancel.isCompleted) cancel.complete();
  }

  Future<void> _sync() async {
    if (_syncing) return;
    final stopwatch = Stopwatch()..start();
    final cancel = _syncCancel = Completer<void>();
    // 全程硬性总超时 120 秒（手动输验证码的等待不计入，见下方顺延）。
    var deadline = DateTime.now().add(syncTotalTimeout);
    setState(() {
      _syncing = true;
      _syncStage = '连接教务…';
      _syncElapsedSeconds = 0;
    });
    _syncTicker?.cancel();
    _syncTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _syncing) {
        setState(() => _syncElapsedSeconds = stopwatch.elapsed.inSeconds);
      }
    });
    void stage(String text) {
      if (mounted) setState(() => _syncStage = text);
    }

    _scheduleService.onProgress = stage;
    Future<T> guard<T>(Future<T> future) =>
        guardSync(future, deadline: deadline, cancelSignal: cancel.future);

    var begun = false;
    var succeeded = false;
    var cancelled = false;
    final revision = _store.revision;
    try {
      stage('连接教务…');
      if (await guard(
        _scheduleService.joinDailySync((review) async {
          if (!mounted || revision != _store.revision) return false;
          return await reviewSchedule(context, review) && mounted;
        }),
      )) {
        if (_store.revision == revision) _snack('课表已同步');
        return;
      }
      if (!mounted || _store.revision != revision) return;
      await guard(_scheduleService.begin());
      begun = true;
      try {
        stage('用已保存登录状态拉取课表…');
        var data = await guard(_scheduleService.trySilentSync());
        const limit = ScheduleService.maxCaptchaAttempts;
        String? notice;
        for (var attempt = 0; data == null && attempt < limit; attempt++) {
          if (!mounted || revision != _store.revision) return;
          stage('连接教务，获取验证码…');
          final challenge = await guard(_scheduleService.fetchCaptcha());
          if (!mounted || revision != _store.revision) return;
          final automatic = CaptchaOcr.isSupported && attempt < limit - 1;
          String? answer;
          if (automatic) {
            stage('识别验证码…');
            answer = await guard(CaptchaOcr.solve(challenge.imageBytes));
          } else {
            // 手动输入不计入总时限：等多久，总闸就顺延多久。
            final sheetStart = DateTime.now();
            answer = await showCaptchaSheet(context, challenge, notice: notice);
            deadline = deadline.add(DateTime.now().difference(sheetStart));
          }
          if (answer == null) {
            if (automatic) continue;
            cancelled = true;
            return;
          }
          stage('登录并拉取课表…');
          try {
            data = await guard(
              _scheduleService.loginAndSync(
                challenge: challenge,
                answer: answer,
              ),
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
        await guard(_scheduleService.confirm(review));
      }
      succeeded = true;
      _snack('课表已同步（${stopwatch.elapsed.inSeconds} 秒）');
    } on SyncCancelledException {
      cancelled = true;
      _snack('已取消同步');
    } on TimeoutException {
      final probe = await _scheduleService.probeServers();
      _snack(
        '同步超时：卡在「$_syncStage」阶段，已用 '
        '${stopwatch.elapsed.inSeconds} 秒。$probe。'
        '请确认已连接校园网后重试；已同步课表可离线查看',
        diagnostic: true,
      );
    } on SchedulePausedException catch (error) {
      cancelled = true;
      _snack(error.message);
    } on ScheduleException catch (error) {
      final silent = _scheduleService.lastSilentError;
      final probe = error is ScheduleNetworkException
          ? '。${await _scheduleService.probeServers()}'
          : '';
      _snack(
        '同步失败（阶段：$_syncStage，已用 ${stopwatch.elapsed.inSeconds} 秒）：'
        '${error.message}'
        '${silent == null || error.message.contains(silent) ? '' : '；静默拉取：$silent'}'
        '$probe',
        diagnostic: true,
      );
    } on StateError {
      _snack('账号或课表已变化，请重新同步');
    } catch (e) {
      _snack(
        '同步失败（阶段：$_syncStage，已用 ${stopwatch.elapsed.inSeconds} 秒）：$e。'
        '教务在校园内网，请连校园网后重试；已同步课表可离线查看',
        diagnostic: true,
      );
    } finally {
      _syncTicker?.cancel();
      _syncTicker = null;
      _syncCancel = null;
      _scheduleService.onProgress = null;
      // 收尾也设上限，保证同步状态一定能复位、租约一定释放，
      // 不会因为保存/发布挂住而永久转圈。begin 失败时也 end，
      // 清掉可能残留的僵尸会话，不堵下一次手动同步。
      try {
        if ((begun || _scheduleService.isBegun) &&
            !succeeded &&
            !cancelled &&
            _store.revision == revision) {
          await _scheduleService.reportFailure().timeout(
            const Duration(seconds: 5),
          );
        }
      } catch (_) {}
      try {
        await _scheduleService.end().timeout(const Duration(seconds: 5));
      } catch (_) {}
      if (mounted) setState(() => _syncing = false);
    }
  }

  void _snack(String message, {bool diagnostic = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        // 诊断文案停留久一点，用户来得及截图发回定位。
        duration: Duration(seconds: diagnostic ? 10 : 4),
      ),
    );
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
        ? IconButton(
            tooltip: '取消同步',
            onPressed: _cancelSync,
            icon: const Icon(Icons.close_rounded, size: 22),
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
            // 同步进度常驻可见（旧版有课表时阶段文案不显示，只剩转圈，
            // 用户无从判断是慢还是卡死）：阶段 + 已用秒数 + 取消。
            if (_syncing)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
                child: Row(
                  children: [
                    const SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '$_syncStage 已用 $_syncElapsedSeconds 秒',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: colors.onSurfaceVariant),
                      ),
                    ),
                    TextButton(onPressed: _cancelSync, child: const Text('取消')),
                  ],
                ),
              ),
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
