import 'dart:async';

import 'package:flutter/rendering.dart'
    show RenderAnimatedOpacity, RenderOpacity;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/app.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/data/electricity_api.dart';
import 'package:newclass/data/electricity_service.dart';
import 'package:newclass/data/schedule_service.dart';
import 'package:newclass/features/calendar/campus_calendar.dart';
import 'package:newclass/features/campus/campus_map.dart';
import 'package:newclass/features/campus/campus_screen.dart';
import 'package:newclass/features/classrooms/classrooms.dart';
import 'package:newclass/features/friends/friends.dart';
import 'package:newclass/features/report/semester_report.dart';
import 'package:newclass/features/schedule/home_layout.dart';
import 'package:newclass/features/schedule/insights.dart';
import 'package:newclass/features/schedule/schedule_preferences.dart';
import 'package:newclass/features/schedule/schedule_screen.dart';
import 'package:newclass/features/settings/settings_screen.dart';
import 'package:newclass/features/study/study_screen.dart';
import 'package:newclass/features/tasks/task_model.dart';
import 'package:newclass/features/tasks/task_store.dart';
import 'package:newclass/features/tasks/tasks.dart';
import 'package:newclass/features/wallpaper/wallpaper.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

const _nativeChannel = MethodChannel('newclass/native');
const _mainLabels = {
  'today': '今日课表',
  'week': '课表',
  'study': '学习',
  'campus': '校园',
  'settings': '设置',
};

Finder _mainTab(String name) => find.byKey(ValueKey('main-$name'));
Finder _campusTab(String name) => find.byKey(ValueKey('campus-$name'));
final _mainIndicator = find.byKey(const ValueKey('main-indicator'));

void _expectMainSelected(WidgetTester tester, String name) {
  for (final MapEntry(key: tab, value: label) in _mainLabels.entries) {
    expect(
      tester.getSemantics(_mainTab(tab)),
      isSemantics(
        label: label,
        hasSelectedState: true,
        isSelected: tab == name,
      ),
      reason: tab,
    );
  }
}

double _indicatorX(WidgetTester tester) {
  expect(_mainIndicator, findsOneWidget);
  return tester.getCenter(_mainIndicator).dx;
}

void _expectIndicatorAt(WidgetTester tester, String name) {
  expect(
    _indicatorX(tester),
    closeTo(tester.getCenter(_mainTab(name)).dx, 0.5),
  );
}

double _pageOpacity(WidgetTester tester, Finder page) {
  // Include the transition around the page and any enclosing route opacity.
  var opacity = 1.0;
  for (
    var parent = tester.renderObject(page).parent;
    parent != null;
    parent = parent.parent
  ) {
    opacity *= switch (parent) {
      RenderAnimatedOpacity(:final opacity) => opacity.value,
      RenderOpacity(:final opacity) => opacity,
      _ => 1.0,
    };
  }
  return opacity;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _openAndReturn(
  WidgetTester tester,
  Finder entry,
  Type page,
) async {
  expect(entry.hitTestable(), findsOneWidget);
  await _tap(tester, entry);
  expect(find.byType(page), findsOneWidget);
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
  expect(find.byType(page), findsNothing);
  expect(entry.hitTestable(), findsOneWidget);
}

class _PendingScheduleService extends ScheduleService {
  _PendingScheduleService({required super.store, required super.widgets});

  final response = Completer<ScheduleData>();
  int beginCount = 0;
  int syncCount = 0;

  @override
  Future<void> begin() async {
    beginCount++;
  }

  @override
  Future<ScheduleData?> trySilentSync() async {
    syncCount++;
    final data = await response.future;
    await store.saveSchedule(data);
    return data;
  }
}

Future<SettingsStore> _pumpApp(
  WidgetTester tester, {
  bool configured = false,
  ScheduleService Function(SettingsStore, WidgetPublisher)?
  createScheduleService,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final store = SettingsStore(prefs, FakeCredentialStore());
  await store.load();
  if (configured) {
    await store.saveSetup(
      account: 'testuser',
      password: 'secret',
      roomNo: '2620',
    );
  }
  final widgets = WidgetPublisher(enabled: false);
  final electricityApi = ElectricityApi(
    client: MockClient((_) async => http.Response('unavailable', 500)),
    baseUrl: 'https://example.test/epay/wxpage/wanxiao',
  );
  addTearDown(electricityApi.close);
  await tester.pumpWidget(
    NewClassApp(
      store: store,
      electricityService: ElectricityService(
        api: electricityApi,
        store: store,
        widgets: widgets,
      ),
      scheduleService:
          createScheduleService?.call(store, widgets) ??
          ScheduleService(store: store, widgets: widgets),
      widgets: widgets,
      enablePlatformServices: false,
    ),
  );
  await tester.pumpAndSettle();
  return store;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('first launch asks for credentials and then opens the shell', (
    tester,
  ) async {
    final store = await _pumpApp(tester);

    expect(find.text('开始使用'), findsOneWidget);
    for (final tab in _mainLabels.keys) {
      expect(_mainTab(tab), findsNothing);
    }

    final fields = find.byType(TextField);
    expect(fields, findsNWidgets(3));
    await tester.enterText(fields.at(0), 'testuser');
    await tester.enterText(fields.at(1), 'secret');
    await tester.enterText(fields.at(2), '2620');
    await tester.pump();

    await _tap(tester, find.text('开始使用'));

    expect(store.isConfigured, isTrue);
    _expectMainSelected(tester, 'today');
    for (final name in ['week', 'study', 'settings', 'campus']) {
      await _tap(tester, _mainTab(name));
      _expectMainSelected(tester, name);
    }
    for (final name in ['overview', 'electricity', 'identity', 'pickup']) {
      expect(_campusTab(name), findsOneWidget);
    }
    await _tap(tester, _campusTab('pickup'));
    expect(find.text('订单号'), findsOneWidget);
    expect(find.text('查询').hitTestable(), findsOneWidget);
  });

  testWidgets(
    'account switch requires a fresh password and preserves setup',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = SettingsStore(
        await SharedPreferences.getInstance(),
        FakeCredentialStore(),
      );
      await store.saveSetup(
        account: 'testuser',
        password: 'secret',
        roomNo: '2620',
      );
      await store.saveScheduleCookies('session-a');
      final revision = store.revision;
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: store,
          child: const MaterialApp(home: Scaffold(body: SettingsScreen())),
        ),
      );
      await _tap(tester, find.text('教务账号'));
      final fields = find.byType(TextFormField);
      expect(fields, findsNWidgets(2));
      expect(tester.widget<TextFormField>(fields.last).initialValue, isEmpty);
      expect(
        tester.widget<TextField>(find.byType(TextField).last).obscureText,
        isTrue,
      );
      await tester.enterText(fields.first, ' student-b ');
      await tester.pump();
      await tester.tap(find.text('保存'));
      await tester.pump();
      expect(find.text('切换教务账号'), findsOneWidget);
      await tester.enterText(fields.last, 'discard-me');
      await tester.pump();
      await _tap(tester, find.text('取消'));
      expect(store.revision, revision);
      expect(store.account, 'testuser');
      expect(store.password, 'secret');
      expect(await store.readScheduleCookies(), 'session-a');

      await _tap(tester, find.text('教务账号'));
      await tester.enterText(fields.first, ' student-b ');
      await tester.enterText(fields.last, ' sample-b ');
      await tester.pump();
      await _tap(tester, find.text('保存'));
      expect(store.account, 'student-b');
      expect(store.password, ' sample-b ');
      expect(store.roomNo, '2620');
      expect(store.revision, revision + 1);
      expect(await store.readScheduleCookies(), isNull);
      expect(find.text('student-b'), findsOneWidget);
      expect(store.isConfigured, isTrue);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'search opens the matching course and clears results on account switch',
    (tester) async {
      final store = await _pumpApp(tester, configured: true);
      await store.saveSchedule(
        ScheduleData(
          semester: '2026-2027-1',
          timeModeId: 'demo',
          weekdays: ScheduleData.weekdayNames,
          slots: ScheduleSlot.fallback,
          notes: const [],
          fetchedAt: DateTime.now(),
          courses: const [
            Course(
              name: '高等数学',
              room: 'A308',
              teacher: '示例老师',
              day: 2,
              sections: [1, 2],
              weeks: [],
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.byTooltip('全局搜索'));
      await tester.enterText(find.byType(TextField), '高数 a308');
      await tester.pumpAndSettle();
      await _tap(tester, find.text('高等数学'));
      expect(find.textContaining('示例老师'), findsWidgets);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await store.saveSetup(
        account: 'different-demo',
        password: 'sample',
        roomNo: '101',
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      await tester.enterText(find.byType(TextField), 'A308');
      await tester.pumpAndSettle();
      expect(find.text('高等数学'), findsNothing);
      expect(find.text('没有找到匹配内容'), findsOneWidget);
    },
  );

  testWidgets('campus map opens from search and returns to the results', (
    tester,
  ) async {
    await _pumpApp(tester, configured: true);
    await _tap(tester, find.byTooltip('全局搜索'));
    await tester.enterText(find.byType(TextField), '地图');
    await tester.pumpAndSettle();
    await _tap(tester, find.text('校园地图'));
    expect(find.byType(CampusMapPage), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('地图'), findsOneWidget);
    expect(find.text('校园地图'), findsOneWidget);
  });

  testWidgets('campus map fits, zooms, pans and resets from the overview', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _pumpApp(tester, configured: true);
    await _tap(tester, _mainTab('campus'));
    final entry = find.text('校园地图');
    final y = tester.getCenter(entry).dy;
    expect(y, greaterThan(tester.getCenter(find.text('空教室查询')).dy));
    expect(y, lessThan(tester.getCenter(find.text('快递取件')).dy));

    const asset = AssetImage('assets/campus_map.webp');
    await tester.runAsync(() => precacheImage(asset, tester.element(entry)));
    await _tap(tester, entry);
    final viewer = find.byType(InteractiveViewer);
    final image = find.image(asset);
    expect(tester.widget<Image>(image).fit, BoxFit.contain);
    final raw = find.descendant(of: image, matching: find.byType(RawImage));
    expect(tester.widget<RawImage>(raw).image, isNotNull);
    final initial = tester.getRect(viewer);
    expect(tester.getRect(image), initial);

    const offset = Offset(30, 0);
    final left = await tester.startGesture(initial.center - offset);
    final right = await tester.startGesture(initial.center + offset);
    await tester.pump();
    await left.moveBy(const Offset(-60, 0));
    await right.moveBy(const Offset(60, 0));
    await tester.pump();
    await left.up();
    await right.up();
    await tester.pumpAndSettle();
    final zoomed = tester.getRect(image);
    expect(zoomed.width, greaterThan(initial.width));
    await tester.drag(viewer, const Offset(60, 0));
    await tester.pumpAndSettle();
    expect(tester.getRect(image).left, greaterThan(zoomed.left));
    await _tap(tester, find.byTooltip('复位'));
    expect(tester.getRect(image), initial);

    await tester.binding.setSurfaceSize(const Size(844, 390));
    await tester.pumpAndSettle();
    expect(tester.getRect(image), tester.getRect(viewer));
    expect(tester.getSize(image).width, greaterThan(initial.width));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    _expectMainSelected(tester, 'campus');
    expect(find.text('空教室查询'), findsOneWidget);
  });

  testWidgets('schedule tools only offer editing, restore and exports', (
    tester,
  ) async {
    final store = await _pumpApp(tester, configured: true);
    final items = find.bySubtype<PopupMenuItem<Object?>>();
    Future<void> expectTools(List<String> labels) async {
      await _tap(tester, find.byTooltip('课表工具'));
      final entries = tester.widgetList<PopupMenuItem<Object?>>(items);
      expect(entries.where((item) => item.enabled), hasLength(labels.length));
      final showSyncTime = store.schedule != null;
      expect(
        entries.where((item) => !item.enabled),
        hasLength(showSyncTime ? 1 : 0),
      );
      if (showSyncTime) {
        expect(
          find.descendant(of: items, matching: find.textContaining('上次同步')),
          findsOneWidget,
        );
      }
      for (final label in labels) {
        expect(
          find.descendant(of: items, matching: find.text(label)),
          findsOneWidget,
        );
      }
    }

    await expectTools(['添加课程或活动']);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final now = DateTime.now();
    await store.saveSchedule(
      ScheduleData(
        semester: 'test',
        timeModeId: 'test',
        weekdays: ScheduleData.weekdayNames,
        slots: ScheduleSlot.fallback,
        courses: const [
          Course(name: '数学', day: 1, sections: [1, 2], weeks: [1]),
          Course(name: '英语', day: 2, sections: [3, 4], weeks: [1]),
        ],
        notes: const [],
        fetchedAt: now,
      ),
    );
    await store.setSemesterStart(now);
    final math = store.schedule!.courses.singleWhere((c) => c.name == '数学');
    await store.saveEdits(store.edits.hide(math.editId));
    await _tap(tester, _mainTab('week'));
    await expectTools(['添加课程或活动', '恢复隐藏', '导出第 1 周图片', '导出学期日历 (.ics)']);
    await _tap(tester, find.text('恢复隐藏'));
    await _tap(tester, find.text('数学'));
    expect(store.edits.hidden, isEmpty);
    expect(find.text('数学'), findsOneWidget);
  });

  testWidgets('home layout and wallpaper open from settings and search', (
    tester,
  ) async {
    await _pumpApp(tester, configured: true);
    const shortcuts = [
      ('自定义今日主页', '主页', HomeLayoutPage),
      ('背景与课表壁纸', '壁纸', WallpaperPage),
    ];
    await _tap(tester, _mainTab('settings'));
    for (final (title, _, page) in shortcuts) {
      final entry = find.text(title);
      await tester.dragUntilVisible(
        entry,
        find.byType(ListView),
        const Offset(0, -240),
      );
      await tester.pumpAndSettle();
      await _openAndReturn(tester, entry, page);
      _expectMainSelected(tester, 'settings');
    }
    await _tap(tester, _mainTab('today'));
    await _tap(tester, find.byTooltip('全局搜索'));
    for (final (title, query, page) in shortcuts) {
      await tester.enterText(find.byType(TextField), query);
      await tester.pumpAndSettle();
      await _openAndReturn(tester, find.text(title), page);
      expect(find.text(query), findsOneWidget);
    }
  });

  testWidgets(
    'all study entries open and return with hidden cards before sync',
    (tester) async {
      final original = homeLayout.value;
      addTearDown(() => homeLayout.value = original);
      homeLayout.value = HomeLayout(hidden: HomeModule.values.toSet());
      final store = await _pumpApp(tester, configured: true);
      expect(store.schedule, isNull);
      expect(find.text('选择主页内容'), findsOneWidget);
      expect(find.byType(TasksCard), findsNothing);
      expect(find.byType(CalendarCard), findsNothing);
      await _tap(tester, _mainTab('study'));
      final study = find.byType(StudyScreen);
      expect(
        find.descendant(of: study, matching: find.text('学习')),
        findsOneWidget,
      );
      for (final (entry, page) in [
        (find.text('作业与待办'), TasksPage),
        (find.text('课程统计'), StatisticsPage),
        (find.text('校历与倒计时'), CalendarPage),
        (find.text('空教室查询'), ClassroomsPage),
        (find.text('好友课表'), FriendsPage),
        (find.text('课表变动'), ChangesPage),
        (find.text('学期回顾'), SemesterReportPage),
        (find.textContaining('课表偏好'), SchedulePreferencesPage),
      ]) {
        await tester.dragUntilVisible(entry, study, const Offset(0, -200));
        await tester.pumpAndSettle();
        await _openAndReturn(tester, entry, page);
        _expectMainSelected(tester, 'study');
        expect(study, findsOneWidget);
      }
      await _tap(tester, _mainTab('today'));
      await _tap(tester, find.text('选择主页内容'));
      expect(find.byType(HomeLayoutPage), findsOneWidget);
      await _tap(tester, find.text('恢复默认'));
      await _tap(tester, find.text('保存'));
      expect(find.byType(TasksCard), findsOneWidget);
      expect(find.byType(CalendarCard), findsOneWidget);
      expect(find.text('尚未同步课表'), findsOneWidget);
      expect(find.byKey(const ValueKey('home-pickup')), findsNothing);
    },
  );

  testWidgets(
    'study summaries follow edits and never show another account’s tasks',
    (tester) async {
      final store = await _pumpApp(tester, configured: true);
      await _tap(tester, _mainTab('study'));
      final tasks = TaskStore.of(store);
      final today = DateUtils.dateOnly(DateTime.now());
      final first = TaskItem(title: '阅读', due: today);
      await tasks.save(tasks.session, first);
      await tasks.save(
        tasks.session,
        TaskItem(title: '练习', due: DateUtils.addDaysToDate(today, 1)),
      );
      await tester.pumpAndSettle();
      expect(find.text('2 项待完成'), findsOneWidget);
      expect(find.text('今日到期 1 项'), findsOneWidget);
      await tasks.toggle(tasks.session, first);
      await tester.pumpAndSettle();
      expect(find.text('1 项待完成'), findsOneWidget);
      expect(find.text('今日到期 0 项'), findsOneWidget);
      await store.updateAccount('second-student', password: 'sample-b');
      await tester.pump();
      expect(find.text('1 项待完成'), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('0 项待完成'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(tasks.session.key, 'broken');
      await tasks.sync();
      await tester.pumpAndSettle();
      expect(find.text('读取失败'), findsOneWidget);
      expect(find.text('0 项待完成'), findsNothing);
    },
  );

  testWidgets('bottom indicator and page animate once for each destination', (
    tester,
  ) async {
    await _pumpApp(tester, configured: true);
    _expectIndicatorAt(tester, 'today');
    final indicatorElement = tester.element(_mainIndicator);

    Future<void> animateTo(String name, Type type) async {
      final page = find.byType(type);
      final destinationX = tester.getCenter(_mainTab(name)).dx;
      final startX = _indicatorX(tester);
      await tester.tap(_mainTab(name));
      await tester.pump();
      _expectMainSelected(tester, name);
      expect(_indicatorX(tester), closeTo(startX, 0.5));
      final startPosition = tester.getTopLeft(page);
      final startOpacity = _pageOpacity(tester, page);

      await tester.pump(const Duration(milliseconds: 80));
      final progress = (_indicatorX(tester) - startX) / (destinationX - startX);
      expect(progress, inExclusiveRange(0.0, 1.0));
      final middlePosition = tester.getTopLeft(page);
      final middleOpacity = _pageOpacity(tester, page);
      expect(middleOpacity, allOf(greaterThan(startOpacity), lessThan(1.0)));

      await tester.pump(const Duration(milliseconds: 200));
      _expectIndicatorAt(tester, name);
      expect(tester.element(_mainIndicator), same(indicatorElement));
      final endPosition = tester.getTopLeft(page);
      final startDistance = (startPosition - endPosition).distance;
      expect(startDistance, greaterThan(0.5));
      expect((middlePosition - endPosition).distance, lessThan(startDistance));
      expect(_pageOpacity(tester, page), 1.0);

      await tester.tap(_mainTab(name));
      await tester.pump();
      expect(tester.getTopLeft(page), endPosition);
      expect(_pageOpacity(tester, page), 1.0);
    }

    await animateTo('campus', CampusScreen);
    final campus = find.byType(CampusScreen);
    final campusState = tester.state(campus);
    await animateTo('settings', SettingsScreen);
    await animateTo('study', StudyScreen);
    await animateTo('week', ScheduleScreen);
    await animateTo('today', ScheduleScreen);
    await _tap(tester, _mainTab('campus'));
    expect(tester.state(campus), same(campusState));
  });

  testWidgets('rapid bottom tab taps settle on the last destination', (
    tester,
  ) async {
    await _pumpApp(tester, configured: true);
    await tester.tap(_mainTab('campus'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));

    for (final name in ['settings', 'study', 'week']) {
      final currentX = _indicatorX(tester);
      await tester.tap(_mainTab(name));
      await tester.pump();
      expect(_indicatorX(tester), closeTo(currentX, 0.5), reason: name);
      _expectMainSelected(tester, name);
      await tester.pump(const Duration(milliseconds: 60));
    }

    await tester.pump(const Duration(milliseconds: 240));
    _expectIndicatorAt(tester, 'week');
    _expectMainSelected(tester, 'week');
    expect(
      tester.widget<ScheduleScreen>(find.byType(ScheduleScreen)).showToday,
      isFalse,
    );
    expect(find.byType(StudyScreen), findsNothing);
    expect(find.byType(CampusScreen), findsNothing);
    expect(find.byType(SettingsScreen), findsNothing);
  });

  testWidgets('disabled animations complete navigation on the first frame', (
    tester,
  ) async {
    final dispatcher = tester.binding.platformDispatcher;
    dispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    addTearDown(dispatcher.clearAccessibilityFeaturesTestValue);
    await _pumpApp(tester, configured: true);
    expect(
      MediaQuery.disableAnimationsOf(tester.element(_mainTab('today'))),
      isTrue,
    );

    for (final (name, type) in [
      ('campus', CampusScreen),
      ('study', StudyScreen),
    ]) {
      final page = find.byType(type);
      await tester.tap(_mainTab(name));
      await tester.pump();
      _expectIndicatorAt(tester, name);
      _expectMainSelected(tester, name);
      final firstFrame = tester.getTopLeft(page);
      expect(_pageOpacity(tester, page), 1.0);

      await tester.pump(const Duration(milliseconds: 280));
      _expectIndicatorAt(tester, name);
      expect(tester.getTopLeft(page), firstFrame);
      expect(_pageOpacity(tester, page), 1.0);
    }
  });

  testWidgets('today and week share an in-flight sync across study', (
    tester,
  ) async {
    late _PendingScheduleService schedule;
    await _pumpApp(
      tester,
      configured: true,
      createScheduleService: (store, widgets) =>
          schedule = _PendingScheduleService(store: store, widgets: widgets),
    );

    final sync = find.byTooltip('同步课表');
    final spinner = find.byType(CircularProgressIndicator);
    await tester.tap(sync);
    await tester.pump();
    expect(spinner, findsOneWidget);
    expect(schedule.beginCount, 1);
    expect(schedule.syncCount, 1);

    await tester.tap(_mainTab('study'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 280));
    _expectMainSelected(tester, 'study');
    expect(find.byType(StudyScreen), findsOneWidget);
    expect(find.byType(ScheduleScreen), findsNothing);
    expect(schedule.beginCount, 1);
    expect(schedule.syncCount, 1);

    await tester.tap(_mainTab('week'));
    await tester.pump();
    expect(find.text('我的课表'), findsOneWidget);
    expect(spinner, findsOneWidget);
    expect(sync, findsNothing);
    expect(schedule.beginCount, 1);
    expect(schedule.syncCount, 1);

    final now = DateTime.now();
    const courseName = '同步测试课程';
    schedule.response.complete(
      ScheduleData(
        semester: 'test',
        timeModeId: 'test',
        weekdays: ScheduleData.weekdayNames,
        slots: const [],
        courses: [
          Course(
            name: courseName,
            day: now.weekday,
            sections: const [1, 2],
            weeks: const [1],
            timeRange: '08:00-09:40',
          ),
        ],
        notes: const [],
        fetchedAt: now,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('第 1 周'), findsOneWidget);
    expect(find.text(courseName), findsOneWidget);
    expect(spinner, findsNothing);
    expect(sync, findsOneWidget);

    await _tap(tester, _mainTab('today'));
    expect(find.text('共 1 节课'), findsOneWidget);
    expect(find.text(courseName), findsOneWidget);
    expect(sync, findsOneWidget);
    expect(schedule.beginCount, 1);
    expect(schedule.syncCount, 1);
  });

  for (final (description, result) in [
    ('opens both shortcuts on success', true),
    ('shows feedback when the app cannot be opened', false),
    ('shows feedback when the native method is unavailable', null),
  ]) {
    testWidgets('campus identity $description', (tester) async {
      final calls = <MethodCall>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_nativeChannel, (call) async {
        if (call.method != 'openCampusIdentity') return null;
        calls.add(call);
        if (result == null) throw MissingPluginException();
        return result;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(_nativeChannel, null),
      );

      await _pumpApp(tester, configured: true);
      await _tap(tester, _mainTab('campus'));
      await _tap(tester, _campusTab('identity'));

      final targets = result == true ? ['pinduoduo', 'taobao'] : ['pinduoduo'];
      for (final target in targets) {
        await _tap(tester, find.byKey(ValueKey('identity-$target')));
        expect(
          find.byType(SnackBar),
          result == true ? findsNothing : findsOneWidget,
        );
      }
      expect(calls.map((call) => call.arguments), [
        for (final target in targets) {'target': target},
      ]);
    });
  }
}
