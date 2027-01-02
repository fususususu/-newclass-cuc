import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'features/cloud/account_sync.dart';
import 'features/cloud/account_sync_page.dart';
import 'features/desktop/desktop_cloud.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'core/background/background_tasks.dart';
import 'core/usage_tracker.dart';
import 'core/ui/app_ui.dart' show AppHaptics;
import 'features/schedule/cat_profile.dart';
import 'core/storage/settings_store.dart';
import 'core/widgets/widget_bridge.dart';
import 'core/widgets/widget_data.dart';
import 'data/foreground_network.dart';
import 'data/schedule_service.dart';
import 'features/calendar/campus_calendar.dart';
import 'features/tasks/tasks.dart';
import 'features/schedule/insights.dart';
import 'features/weather/weather_service.dart';
import 'theme/app_background.dart';
import 'theme/appearance.dart';
import 'features/campus/campus_screen.dart';
import 'features/schedule/schedule_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/setup/setup_screen.dart';
import 'features/exams/academic_store.dart';
import 'features/study/study_screen.dart';
import 'features/update/update_preferences.dart';
import 'theme/app_theme.dart';

part 'main_shell.dart';

class NewClassApp extends StatefulWidget {
  const NewClassApp({
    super.key,
    required this.store,
    required this.scheduleService,
    required this.widgets,
    this.enablePlatformServices = true,
    this.now = DateTime.now,
    this.usage,
  });

  final SettingsStore store;
  final ScheduleService scheduleService;
  final WidgetPublisher widgets;
  final bool enablePlatformServices;
  final UsageTracker? usage;
  final DateTime Function() now;

  @override
  State<NewClassApp> createState() => _NewClassAppState();
}

enum _MainTab { today, week, study, campus, settings }

typedef _Destination = ({_MainTab main, CampusTab campus});

class _NewClassAppState extends State<NewClassApp> with WidgetsBindingObserver {
  late final _academic = AcademicStore(widget.store);
  final _destination = ValueNotifier<_Destination>((
    main: _MainTab.today,
    campus: CampusTab.overview,
  ));
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  StreamSubscription<Uri?>? _widgetClickSubscription;

  final _taskShares = TaskShareReceiver();
  bool _startingPlatform = false;
  int? _silentRefreshRevision;
  int? _lastRevision;
  bool _openedFromShortcut = false;

  // resume/启动任务风暴治理：planner（任务/校历/天气）去抖后
  // 错峰延迟到空闲再跑，距上次刷新 <10 分钟直接跳过，手动
  // 同步进行中推迟到同步结束，避免回前台瞬间多路网络+锁
  // 争抢把界面和同步一起拖卡。
  Timer? _plannerTimer;
  final _plannerStagger = <Timer>[];
  DateTime? _lastPlannerRefresh;
  DateTime? _lastResumeAt;

  void _onIdentityChanged() {
    if (_lastRevision == widget.store.revision) return;
    _lastRevision = widget.store.revision;
    // 切账号立即同步任务投影，清掉旧账号小组件数据，不等去抖。
    _lastPlannerRefresh = null;
    unawaited(syncTasks(widget.store).catchError((_) {}));
  }

  void _refreshPlanner({Duration delay = const Duration(milliseconds: 600)}) {
    if (!widget.enablePlatformServices) return;
    _onIdentityChanged();
    final last = _lastPlannerRefresh;
    if (last != null &&
        DateTime.now().difference(last) < const Duration(minutes: 10)) {
      return;
    }
    _plannerTimer?.cancel();
    _plannerTimer = Timer(delay, _runPlannerRefresh);
  }

  void _runPlannerRefresh() {
    _plannerTimer = null;
    if (!mounted || !widget.enablePlatformServices) return;
    if (ForegroundNetwork.isBusy) {
      // 手动同步优先：planner 推迟到同步空闲后再跑。
      _plannerTimer = Timer(const Duration(seconds: 2), _runPlannerRefresh);
      return;
    }
    _lastPlannerRefresh = DateTime.now();
    unawaited(syncTasks(widget.store).catchError((_) {}));
    for (final timer in _plannerStagger) {
      timer.cancel();
    }
    _plannerStagger.clear();
    _staggerPlanner(const Duration(seconds: 1), refreshCalendar);
    _staggerPlanner(const Duration(seconds: 2), refreshWeatherIfNeeded);
    _staggerPlanner(const Duration(seconds: 4), () => _academic.refresh());
  }

  /// 错峰任务到点时若手动同步刚开始，推迟重试而不是直接丢弃
  /// （否则 10 分钟节流内校历/天气整轮被跳过）。
  void _staggerPlanner(Duration delay, Future<void> Function() task) {
    late final Timer timer;
    timer = Timer(delay, () {
      _plannerStagger.remove(timer);
      if (!mounted || !widget.enablePlatformServices) return;
      if (ForegroundNetwork.isBusy) {
        _staggerPlanner(const Duration(seconds: 2), task);
        return;
      }
      unawaited(task().catchError((_) {}));
    });
    _plannerStagger.add(timer);
  }

  @override
  void initState() {
    super.initState();
    if (syncEndpoint.isNotEmpty) AccountSync.instance.attach(widget.store, _academic);
    WidgetsBinding.instance.addObserver(this);
    if (!widget.enablePlatformServices &&
        defaultTargetPlatform == TargetPlatform.windows) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_academic.ensureLoaded());
      });
    }
    if (widget.enablePlatformServices) {
      _startingPlatform = _mobile;
      _lastRevision = widget.store.revision;
      widget.store.addListener(_onIdentityChanged);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_academic.ensureLoaded());
        if (_mobile) {
          widget.usage?.foreground(
            WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
          );
          unawaited(syncWidgetPalette());
        }
        // 启动先让首帧落地，planner 延迟到空闲再错峰刷新。
        _refreshPlanner(delay: const Duration(milliseconds: 1500));
        unawaited(_initPlatform());
      });
    }
  }

  static const _launch = MethodChannel('newclass/launch');
  bool get _ios => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  bool get _mobile =>
      _ios || (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  Future<void> _initPlatform() async {
    if (!_mobile) return;
    _taskShares.start(_navigatorKey, widget.store);
    try {
      if (_ios) {
        _launch.setMethodCallHandler((call) async {
          if (mounted && call.method == 'open' && call.arguments is String) {
            _applyWidgetUri(Uri.tryParse(call.arguments as String));
          }
        });
        final initial = await _launch.invokeMethod<String>('ready');
        if (mounted && initial != null) _applyWidgetUri(Uri.tryParse(initial));
      } else {
        var receivedClick = false;
        _widgetClickSubscription = widgetClickStream().listen((uri) {
          if (!mounted || uri == null) return;
          receivedClick = true;
          _applyWidgetUri(uri);
        });
        final initial = await initialWidgetLaunch();
        if (!mounted) return;
        if (!receivedClick) _applyWidgetUri(initial);
      }
    } catch (_) {}
    try {
      await initBackgroundRefresh();
    } catch (_) {}
    if (!mounted) return;
    try {
      await widget.store.reloadCaches(publish: true);
    } catch (_) {}
    _startingPlatform = false;
    if (!mounted) return;
    if (widget.store.isConfigured) {
      unawaited(_refreshScheduleSilently(reload: false));
      final context = _navigatorKey.currentState?.overlay?.context;
      if (!_openedFromShortcut &&
          !_taskShares.busy &&
          context != null &&
          context.mounted) {
        await checkAutomaticUpdate(context).catchError((_) {});
      }
    }
  }

  // 全天可同步。只由启动和回前台触发，启动时已重载并发布过缓存。
  Future<void> _refreshScheduleSilently({bool reload = true}) async {
    final store = widget.store;
    final revision = store.revision;
    if (!widget.enablePlatformServices ||
        !_mobile ||
        _startingPlatform ||
        !store.isConfigured ||
        _silentRefreshRevision == revision) {
      return;
    }
    // 缓存锁或教务请求仍在等待时，同一账号的恢复事件复用本轮刷新。
    _silentRefreshRevision = revision;
    try {
      if (reload) await store.reloadCaches();
      if (!mounted ||
          widget.store != store ||
          store.revision != revision ||
          !store.isConfigured) {
        return;
      }
      await widget.scheduleService.maybeDailySilentSync();
    } catch (_) {
      // 静默刷新失败时保留当前课表，下一次恢复可重新检查。
    } finally {
      if (_silentRefreshRevision == revision) _silentRefreshRevision = null;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_mobile && widget.enablePlatformServices) {
      widget.usage?.foreground(state == AppLifecycleState.resumed);
    }
    if (state == AppLifecycleState.resumed) {
      // 系统可能连发 resumed：2 秒内重复事件只处理一次。
      final now = widget.now();
      final last = _lastResumeAt;
      if (last != null && now.difference(last) < const Duration(seconds: 2)) {
        return;
      }
      _lastResumeAt = now;
      _refreshPlanner();
      unawaited(_refreshScheduleSilently());
    }
  }

  void _applyWidgetUri(Uri? uri) {
    if (uri?.scheme != 'newclass') return;
    _openedFromShortcut = true;
    final previous = _destination.value;
    _destination.value = switch (uri!.host) {
      'schedule' || 'cat' => (main: _MainTab.today, campus: previous.campus),
      // 已下线的快递身份码/外卖查询深链落到校园总览，不再打开对应功能。
      'identity' ||
      'pickup' => (main: _MainTab.campus, campus: CampusTab.overview),
      'study' => (main: _MainTab.study, campus: previous.campus),
      'week' => (main: _MainTab.week, campus: previous.campus),
      'settings' ||
      'update' => (main: _MainTab.settings, campus: previous.campus),
      _ => previous,
    };
    if (!widget.store.isConfigured) return;
    if (const {
      'calendar',
      'changes',
      'tasks',
      'update',
      'cat',
    }.contains(uri.host)) {
      unawaited(_openPlanner(uri.host));
    }
  }

  Future<void> _openPlanner(String host) async {
    await widget.store.reloadCaches();
    final navigator = _navigatorKey.currentState;
    if (!mounted || navigator == null || !widget.store.isConfigured) return;
    final overlay = navigator.overlay;
    if (host == 'update') {
      if (overlay != null) await openUpdateCenter(overlay.context);
      return;
    }
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => switch (host) {
          'calendar' => const CalendarPage(),
          'changes' => const ChangesPage(),
          'cat' => const CatProfilePage(),
          _ => const TasksPage(),
        },
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _plannerTimer?.cancel();
    for (final timer in _plannerStagger) {
      timer.cancel();
    }
    widget.store.removeListener(_onIdentityChanged);
    if (syncEndpoint.isNotEmpty) AccountSync.instance.detach();
    _academic.dispose();
    _taskShares.dispose();
    widget.usage?.foreground(false);
    _widgetClickSubscription?.cancel();
    if (_ios && widget.enablePlatformServices) {
      _launch.setMethodCallHandler(null);
    }
    _destination.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        if (_mobile && widget.usage != null)
          ChangeNotifierProvider<UsageTracker>.value(value: widget.usage!),
        ChangeNotifierProvider<SettingsStore>.value(value: widget.store),
        ChangeNotifierProvider<AcademicStore>.value(value: _academic),
        Provider<ScheduleService>.value(value: widget.scheduleService),
        Provider<WidgetPublisher>.value(value: widget.widgets),
      ],
      child: ValueListenableBuilder<String>(
        valueListenable: appPalette,
        builder: (_, palette, _) => MaterialApp(
          title: '协和',
          debugShowCheckedModeBanner: false,
          navigatorKey: _navigatorKey,
          theme: AppTheme.light(palette),
          darkTheme: AppTheme.dark(palette),
          themeMode: ThemeMode.system,
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          scrollBehavior: const _SmoothScrollBehavior(),
          home: _RootGate(destination: _destination, now: widget.now),
        ),
      ),
    );
  }
}

/// 全局滚动：安卓原生钳制物理（弹性物理过滚时整页内容持续
/// 位移重绘，老机型拖影）+ 去边缘辉光。
class _SmoothScrollBehavior extends MaterialScrollBehavior {
  const _SmoothScrollBehavior();
  @override
  Set<PointerDeviceKind> get dragDevices =>
      defaultTargetPlatform == TargetPlatform.windows
      ? {...super.dragDevices, PointerDeviceKind.mouse}
      : super.dragDevices;

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const ClampingScrollPhysics(parent: AlwaysScrollableScrollPhysics());

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;
}

class _RootGate extends StatelessWidget {
  const _RootGate({required this.destination, required this.now});

  final DateTime Function() now;

  final ValueNotifier<_Destination> destination;

  @override
  Widget build(BuildContext context) {
    return Selector<SettingsStore, bool>(
      selector: (_, store) => store.isConfigured,
      // 即时切换，不用 AnimatedSwitcher 交叉淡化（重影来源）。
      builder: (context, configured, _) => configured
          ? _MainShell(
              key: const ValueKey('main'),
              destination: destination,
              now: now,
            )
          : const SetupScreen(key: ValueKey('setup')),
    );
  }
}
