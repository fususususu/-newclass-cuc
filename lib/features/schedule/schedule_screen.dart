import 'package:flutter/foundation.dart' show ValueListenable,defaultTargetPlatform,TargetPlatform;

import 'dart:async';
import 'dart:math' as math;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/course.dart';
import '../../core/models/schedule_data.dart';
import '../../core/schedule/schedule_change_marks.dart';
import '../../core/schedule/schedule_preferences.dart';
import '../../core/schedule/sync_deadline.dart';
import '../../core/schedule/study_insights.dart';
import '../../core/schedule/today_agenda.dart';
import '../../core/storage/settings_store.dart';
import '../../core/ui/app_ui.dart';
import '../../data/captcha_ocr.dart';
import '../../data/schedule_api.dart';
import '../../data/schedule_service.dart';
import '../briefing/briefing.dart';
import '../calendar/campus_calendar.dart';
import '../campus/campus_map.dart';
import '../campus/campus_places.dart';
import '../exams/exam_center.dart';
import '../launch/orbit_period.dart';
import '../search/global_search.dart';
import '../student/profile_page.dart';
import '../tasks/tasks.dart';
import '../weather/campus_weather.dart';
import 'campus_cat.dart';
import 'cat_profile.dart';
import 'home_layout.dart';
import 'lesson_countdown.dart';
import 'schedule_preferences.dart' show pickScheduleDate, SemesterBrowser;
import 'captcha_sheet.dart';
import 'schedule_sync_review.dart';
import 'schedule_layout.dart'
    show
        changeMarkColors,
        dragScheduleCourse,
        ScheduleRows,
        scheduleCourseAccent;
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
    this.visibility,
    this.now = DateTime.now,
  });

  final bool showToday;
  final bool active;

  /// 主壳下发的稳定可见性监听器：切 tab 不翻转构造参数，
  /// 避免离开/进入时整页 rebuild，只有时钟与小部件响应。
  final ValueListenable<bool>? visibility;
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
  // 同步阶段/秒数只驱动进度行局部刷新：此前每秒 setState 整页
  // （含今日列表/周网格头部）重建，同步期间滚动明显卡顿。
  final _syncProgress = ValueNotifier<({String stage, int seconds})>((
    stage: '正在同步课表…',
    seconds: 0,
  ));
  String get _syncStage => _syncProgress.value.stage;
  Timer? _syncTicker;
  Completer<void>? _syncCancel;
  bool get _showToday => widget.showToday;
  bool get _visible => widget.visibility?.value ?? widget.active;

  DateTime? _lastStart;
  ScheduleData? _lastSchedule;

  // Each view keeps its own header, viewport constraints and scroll position.
  // Sharing a header forced the hidden list/grid to relayout on every switch.
  Widget? _todayFrame;
  Widget? _weekFrame;
  late final ValueNotifier<bool> _todayVisible;

  // 每分钟时钟 tick 只需刷新今日页；缓存周视图 widget 与派生数据，
  // 输入未变时整棵隐藏子树跳过 rebuild。
  (ScheduleData?, int)? _weekCoursesKey;
  List<Course> _weekCoursesCache = const [];
  (ScheduleData?, DateTime?, DateTime)? _agendaKey;
  TodayAgenda? _agendaCache;
  Object? _weekGridKey;
  Widget? _weekGridCache;
  final _headers = <bool, (Object, Widget)>{};
  Object? _agendaWidgetKey;
  Widget? _agendaWidgetCache;
  Object? _changeBarKey;
  Widget? _changeBarCache;

  @override
  void initState() {
    super.initState();
    _store = context.read<SettingsStore>();
    _scheduleService = context.read<ScheduleService>();
    _previous = widget.now();
    _todayVisible = ValueNotifier(_visible && _showToday);
    _week = _store.currentWeek(_previous);
    _lastStart = _store.semesterStart;
    _lastSchedule = _store.schedule;
    _store.addListener(_onStoreChanged);
    widget.visibility?.addListener(_onVisibilityChanged);
    WidgetsBinding.instance.addObserver(this);
    _scheduleTick(_previous);
    if(defaultTargetPlatform==TargetPlatform.windows&&_store.isConfigured&&_store.schedule==null){
     WidgetsBinding.instance.addPostFrameCallback((_){if(mounted&&_visible)_sync();});
    }
  }

  void _onVisibilityChanged() {
    _todayVisible.value = _visible && _showToday;
    if (_visible) {
      _refreshClock();
    } else {
      _clock?.cancel();
    }
  }

  void _scheduleTick(DateTime now) {
    _clock?.cancel();
    if (!_visible) return;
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

  @override
  void didUpdateWidget(ScheduleScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visibility != widget.visibility) {
      oldWidget.visibility?.removeListener(_onVisibilityChanged);
      widget.visibility?.addListener(_onVisibilityChanged);
    }
    if (oldWidget.visibility != widget.visibility ||
        oldWidget.active != widget.active ||
        oldWidget.showToday != widget.showToday) {
      _onVisibilityChanged();
    }
  }

  void _refreshClock() {
    if (!_visible) return;
    final now = widget.now();
    _scheduleTick(now);
    // 同一分钟内切回不重建；隐藏页不整页重建。
    final minuteChanged =
        now.year != _previous.year ||
        now.month != _previous.month ||
        now.day != _previous.day ||
        now.hour != _previous.hour ||
        now.minute != _previous.minute;
    if (_visible &&
        minuteChanged &&
        (_showToday || !DateUtils.isSameDay(_previous, now))) {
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
    widget.visibility?.removeListener(_onVisibilityChanged);
    _clock?.cancel();
    _syncTicker?.cancel();
    _todayVisible.dispose();
    _syncProgress.dispose();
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
    _syncProgress.value = (stage: '连接教务…', seconds: 0);
    setState(() => _syncing = true);
    _syncTicker?.cancel();
    _syncTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _syncing) {
        final seconds = stopwatch.elapsed.inSeconds;
        if (seconds != _syncProgress.value.seconds) {
          _syncProgress.value = (
            stage: _syncProgress.value.stage,
            seconds: seconds,
          );
        }
      }
    });
    void stage(String text) {
      if (mounted && text != _syncProgress.value.stage) {
        _syncProgress.value = (
          stage: text,
          seconds: _syncProgress.value.seconds,
        );
      }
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
          } on ScheduleNetworkException {
            // 登录 POST 被重置等瞬时网络失败：换新验证码整轮
            // 重试（会话/验证码已失效，不能原地重发），
            // 最后一轮仍失败才把错误抛给用户。
            if (attempt == limit - 1) rethrow;
            notice = '登录连接中断，已自动重试';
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
        '$probe [$kSyncDiagBuild]',
        diagnostic: true,
      );
    } on StateError {
      _snack('账号或课表已变化，请重新同步');
    } catch (e) {
      _snack(
        '同步失败（阶段：$_syncStage，已用 ${stopwatch.elapsed.inSeconds} 秒）：$e。'
        '教务在校园内网，请连校园网后重试；已同步课表可离线查看 [$kSyncDiagBuild]',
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
      sheetAnimationStyle: AnimationStyle.noAnimation,
      context: context,
      isScrollControlled: true,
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
                    ValueListenableBuilder(
                      valueListenable: _syncProgress,
                      builder: (_, progress, _) =>
                          LoadingPlaceholder(label: progress.stage),
                    )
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

  /// 头部缓存：切今日/周视图或分钟 tick 时，输入未变的头部
  /// （含天气、猫、工具栏）不整棵重建。
  Widget _cachedHeader(
    BuildContext context,
    DateTime now,
    TodayAgenda? agenda,
    DateTime first,
  ) {
    final key = (
      Theme.of(context),
      agenda,
      _week,
      _selectedDate,
      _syncing,
      _store.canUndoScheduleEdit,
      _store.schedule != null,
      _store.maxWeek,
      DateUtils.dateOnly(now),
    );
    final cached = _headers[_showToday];
    if (cached != null && cached.$1 == key) return cached.$2;
    final colors = Theme.of(context).colorScheme;
    final hasData = _store.schedule != null;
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
      week: _showToday ? _store.currentWeek(now) : _week,
      day: _showToday ? now.weekday : day,
    );
    final header = _showToday
        ? _TodayHeader(
            now: now,
            agenda: agenda,
            visibility: _todayVisible,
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
                        icon: const Icon(Icons.expand_more_rounded, size: 24),
                        label: Text('第 $_week 周'),
                        style: TextButton.styleFrom(
                          padding: EdgeInsets.zero,
                          textStyle: Theme.of(context).textTheme.headlineSmall,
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
                        if (hasData)
                          IconButton(
                            tooltip: '多学期课表',
                            icon: const Icon(Icons.date_range_outlined),
                            onPressed: () => Navigator.push(context,MaterialPageRoute<void>(builder:(_)=>const SemesterBrowser())),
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
                            textStyle: Theme.of(context).textTheme.bodyMedium,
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
                            onPressed: _week > 1 ? () => _shiftWeek(-1) : null,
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
          );
    _headers[_showToday] = (key, header);
    return header;
  }

  Widget _cachedAgendaWidget(
    BuildContext context,
    DateTime now,
    TodayAgenda? agenda,
  ) {
    final key = (agenda, DateUtils.dateOnly(now), agenda == null && _syncing);
    if (_agendaWidgetKey == key && _agendaWidgetCache != null) {
      return _agendaWidgetCache!;
    }
    _agendaWidgetKey = key;
    return _agendaWidgetCache = _DayAgenda(
      key: ValueKey(DateUtils.dateOnly(now)),
      agenda: agenda,
      visibility: _todayVisible,
      now: now,
      empty: agenda == null ? _emptySchedule(context) : null,
      onOpen: _showCourse,
    );
  }

  Widget _cachedChangeBar() {
    final courses = _weekCourses;
    final key = (_week, courses);
    if (_changeBarKey == key && _changeBarCache != null) {
      return _changeBarCache!;
    }
    _changeBarKey = key;
    final week = _week;
    return _changeBarCache = _WeekChangeBar(
      week: week,
      courses: courses,
      onOpen: (course) => _showCourse(course, week),
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = widget.now();
    final schedule = _store.schedule;
    final agenda = _agenda(now);
    final colors = Theme.of(context).colorScheme;
    final first = _weekStart(now);
    final frame = _ScheduleFrame(
      header: _cachedHeader(context, now, agenda, first),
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
                  if (MediaQuery.disableAnimationsOf(context))
                    const Icon(Icons.sync_rounded, size: 14)
                  else
                    const SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ValueListenableBuilder(
                      valueListenable: _syncProgress,
                      builder: (_, progress, _) => Text(
                        '${progress.stage} 已用 ${progress.seconds} 秒',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: colors.onSurfaceVariant),
                      ),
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
          if (!_showToday && agenda != null) _cachedChangeBar(),
          if (!_showToday) ExamAgendaStrip(now: now, weekStart: first),
          Expanded(
            child: _refreshable(
              _showToday
                  ? _cachedAgendaWidget(context, now, agenda)
                  : agenda == null
                  ? SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(20),
                      child: _emptySchedule(context),
                    )
                  : _cachedWeekGrid(first, now),
            ),
          ),
        ],
      ),
    );
    if (_showToday) {
      _todayFrame = frame;
    } else {
      _weekFrame = frame;
    }
    Widget page(bool visible, Widget? child) => Offstage(
      offstage: !visible,
      child: TickerMode(
        enabled: visible,
        child: ExcludeFocus(
          excluding: !visible,
          child: child ?? const SizedBox.shrink(),
        ),
      ),
    );
    return SafeArea(
      bottom: false,
      child: Stack(
        fit: StackFit.expand,
        children: [
          page(_showToday, _todayFrame),
          page(!_showToday, _weekFrame),
        ],
      ),
    );
  }
}

/// 本周调停补课汇总条：本周有变动时显示在课表上方，点开逐条列表。
class _WeekChangeBar extends StatelessWidget {
  const _WeekChangeBar({
    required this.week,
    required this.courses,
    required this.onOpen,
  });
  final int week;
  final List<Course> courses;
  final ValueChanged<Course> onOpen;

  @override
  Widget build(BuildContext context) {
    final changes = weekChangeCourses(courses, week);
    if (changes.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    int count(ChangeMarkKind kind) =>
        changes.where((c) => changeMark(c)!.kind == kind).length;
    final parts = [
      if (count(ChangeMarkKind.cancelled) > 0)
        '停 ${count(ChangeMarkKind.cancelled)}',
      if (count(ChangeMarkKind.movedAway) + count(ChangeMarkKind.movedIn) > 0)
        '调 ${count(ChangeMarkKind.movedAway) + count(ChangeMarkKind.movedIn)}',
      if (count(ChangeMarkKind.makeup) > 0) '补 ${count(ChangeMarkKind.makeup)}',
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 2, 20, 6),
      child: Material(
        color: dark ? const Color(0xFF3A2A14) : const Color(0xFFFFF3D6),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: Color(0xFFF08C00), width: 1.3),
        ),
        clipBehavior: Clip.hardEdge,
        child: InkWell(
          onTap: () => showModalBottomSheet<void>(
            sheetAnimationStyle: AnimationStyle.noAnimation,
            context: context,
            showDragHandle: true,
            builder: (sheetContext) => SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '第 $week 周课表变动 · ${changes.length} 处',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 6),
                    for (final course in changes)
                      Builder(
                        builder: (context) {
                          final mark = changeMark(course)!;
                          final tone = changeMarkColors(mark.kind, dark: dark);
                          return InkWell(
                            onTap: () {
                              Navigator.pop(sheetContext);
                              onOpen(course);
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    width: 21,
                                    height: 21,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: tone.accent,
                                      shape: BoxShape.circle,
                                    ),
                                    child: Text(
                                      mark.badge,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 12,
                                        height: 1,
                                        fontWeight: FontWeight.w900,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 9),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '周${_days[course.day - 1]} ${course.periodLabel} · ${course.name}',
                                          style: theme.textTheme.bodyMedium
                                              ?.copyWith(
                                                fontWeight: FontWeight.w800,
                                              ),
                                        ),
                                        Text(
                                          mark.label,
                                          style: theme.textTheme.bodyMedium
                                              ?.copyWith(
                                                color: tone.ink,
                                                fontWeight: FontWeight.w800,
                                              ),
                                        ),
                                        if (course.note.trim().isNotEmpty)
                                          Text(
                                            course.note.trim(),
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                                  color: theme
                                                      .colorScheme
                                                      .onSurfaceVariant,
                                                  height: 1.4,
                                                ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                const Icon(
                  Icons.campaign_rounded,
                  color: Color(0xFFF08C00),
                  size: 19,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '本周 ${changes.length} 处调停补课变动（${parts.join(' · ')}）',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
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
