import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/ui/app_ui.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/data/schedule_service.dart';
import 'package:newclass/features/schedule/home_layout.dart';
import 'package:newclass/features/schedule/schedule_screen.dart';
import 'package:newclass/features/schedule/schedule_tools.dart';
import 'package:newclass/features/weather/campus_weather.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

final _now = DateTime(2026, 12, 7, 8, 30);
final _data = ScheduleData(
  semester: '2026-2027-1',
  timeModeId: 'test',
  weekdays: ScheduleData.weekdayNames,
  slots: ScheduleSlot.fallback,
  courses: const [
    Course(
      name: '交互设计',
      day: 1,
      sections: [1, 2, 3, 4],
      weeks: [1],
      timeRange: '08:00-11:40',
      room: '教室 201',
      teacher: '陈老师',
      note: '携带草图',
    ),
  ],
  notes: const [],
  fetchedAt: _now,
);

class _Sync extends ScheduleService {
  _Sync(SettingsStore store)
    : super(store: store, widgets: WidgetPublisher(enabled: false));

  int calls = 0;
  final response = Completer<ScheduleData>();

  @override
  Future<void> begin() async {}

  @override
  Future<ScheduleData?> trySilentSync() {
    calls++;
    return response.future;
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    final previous = homeLayout.value;
    homeLayout.value = const HomeLayout(
      order: [HomeModule.timer, HomeModule.agenda],
    );
    addTearDown(() => homeLayout.value = previous);
  });

  Future<_Sync> pumpSchedule(
    WidgetTester tester, {
    bool today = true,
    bool cached = true,
    bool reduce = false,
  }) async {
    final store = SettingsStore(
      await SharedPreferences.getInstance(),
      FakeCredentialStore(),
    );
    if (cached) {
      await store.saveSchedule(_data);
      await store.setSemesterStart(DateUtils.dateOnly(_now));
    }
    final service = _Sync(store);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: store),
          Provider<ScheduleService>.value(value: service),
        ],
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: reduce),
            child: child!,
          ),
          home: Scaffold(
            body: ScheduleScreen(showToday: today, now: () => _now),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return service;
  }

  for (final today in [true, false]) {
    final tab = today ? '今日' : '周课表';
    testWidgets('$tab原地长按打开快捷操作，点击详情不修改课程', (tester) async {
      final service = await pumpSchedule(tester, today: today);
      final title = find.text('交互设计');
      await tester.ensureVisible(title);
      await tester.longPress(title);
      await tester.pumpAndSettle();
      expect(find.text('添加作业'), findsOneWidget);
      expect(tester.widget<CourseActions>(find.byType(CourseActions)).week, 1);
      await tester.tap(find.text('课程详情'));
      await tester.pumpAndSettle();
      expect(find.text('备注'), findsOneWidget);
      expect(service.store.edits.isEmpty, isTrue);
    });

    testWidgets('$tab列表不足一屏也能下拉刷新，同步中不重复请求', (tester) async {
      final service = await pumpSchedule(
        tester,
        today: today,
        cached: !today,
        reduce: today,
      );
      Future<void> pull() async {
        await tester.drag(find.byType(RefreshIndicator), const Offset(0, 450));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
      }

      await pull();
      expect(service.calls, 1);
      if (today) {
        expect(find.byType(LoadingPlaceholder), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
      } else {
        expect(find.text('交互设计'), findsOneWidget);
        expect(find.byType(LoadingPlaceholder), findsNothing);
      }
      await pull();
      expect(service.calls, 1);
      service.response.complete(_data);
      await tester.pumpAndSettle();
      expect(find.byType(LoadingPlaceholder), findsNothing);
      expect(find.byTooltip('同步课表'), findsOneWidget);
    });
  }

  testWidgets('减少动态效果时课程卡片立即收起和展开', (tester) async {
    await pumpSchedule(tester, reduce: true);
    final toggle = find.byTooltip('展开课程信息');
    final room = find.descendant(
      of: find.byKey(const ValueKey('home-agenda')),
      matching: find.text('教室 201'),
    );
    await tester.ensureVisible(toggle);
    expect(room, findsOneWidget);
    expect(find.text('携带草图'), findsNothing);
    await tester.tap(toggle);
    await tester.pump();
    expect(find.text('陈老师'), findsOneWidget);
    expect(find.text('携带草图'), findsOneWidget);
    expect(room, findsOneWidget);
    await tester.tap(find.byTooltip('收起课程信息'));
    await tester.pump();
    expect(find.text('携带草图'), findsNothing);
    expect(find.text('陈老师'), findsNothing);
    expect(find.text('交互设计'), findsOneWidget);
    expect(room, findsOneWidget);
    await tester.tap(toggle);
    await tester.pump();
    expect(find.text('携带草图'), findsOneWidget);
  });

  testWidgets('天气只在首个可见位置进入页头，排序、隐藏及恢复时保留一个入口', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.binding.setSurfaceSize(const Size(414, 896));
    const layout = HomeLayout(
      order: [HomeModule.timer, HomeModule.weather, HomeModule.agenda],
    );
    homeLayout.value = layout;
    await pumpSchedule(tester);
    final weather = find.byType(CampusWeather);
    final timer = find.byKey(const ValueKey('home-timer'));
    expect(tester.widget<CampusWeather>(weather).compact, isFalse);
    expect(
      tester.getTopLeft(weather).dy,
      greaterThan(tester.getTopLeft(timer).dy),
    );
    homeLayout.value = layout.move(1, 0);
    await tester.pumpAndSettle();
    expect(tester.widget<CampusWeather>(weather).compact, isTrue);
    expect(
      tester.getTopLeft(weather).dy,
      lessThan(tester.getTopLeft(timer).dy),
    );
    homeLayout.value = layout.toggle(HomeModule.weather, false);
    await tester.pumpAndSettle();
    expect(weather, findsNothing);
    homeLayout.value = layout.toggle(HomeModule.timer, false);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    await tester.binding.setSurfaceSize(const Size(320, 568));
    await tester.pumpAndSettle();
    expect(tester.widget<CampusWeather>(weather).compact, isTrue);
    expect(find.byTooltip('同步课表'), findsOneWidget);
    expect(find.byTooltip('全局搜索'), findsOneWidget);
    expect(find.byTooltip('课表工具'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('平板按顺序分栏，窄屏大字回到单栏，横屏不溢出', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.binding.setSurfaceSize(const Size(1024, 768));
    await pumpSchedule(tester);
    final timer = find.byKey(const ValueKey('home-timer'));
    final agenda = find.byKey(const ValueKey('home-agenda'));
    expect(
      tester.getTopLeft(agenda).dx,
      greaterThan(tester.getTopLeft(timer).dx),
    );
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    await tester.binding.setSurfaceSize(const Size(320, 568));
    await tester.pumpAndSettle();
    // With a large font, the next module may be outside the lazy viewport.
    final scrollable = find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first;
    final position = tester.state<ScrollableState>(scrollable).position;
    final timerOffset = tester.getTopLeft(timer).dy + position.pixels;
    await tester.scrollUntilVisible(agenda, 80, scrollable: scrollable);
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(agenda).dy + position.pixels,
      greaterThan(timerOffset),
    );
    expect(tester.takeException(), isNull);
    await tester.binding.setSurfaceSize(const Size(740, 280));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await pumpSchedule(tester, today: false);
    expect(tester.takeException(), isNull);
  });

  testWidgets('轻触反馈默认关闭，开关保存后立即生效', (tester) async {
    final calls = <Object?>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') calls.add(call.arguments);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    const app = MaterialApp(home: Scaffold(body: HapticFeedbackTile()));
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    await AppHaptics.tap();
    expect(calls, isEmpty);
    await tester.tap(find.text('轻触反馈'));
    await tester.pumpAndSettle();
    expect(calls, ['HapticFeedbackType.selectionClick']);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isTrue,
    );
    await tester.tap(find.text('轻触反馈'));
    await tester.pumpAndSettle();
    await AppHaptics.tap();
    expect(calls, hasLength(1));
  });
}
