import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/schedule/schedule_preferences.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/data/schedule_service.dart';
import 'package:newclass/features/schedule/schedule_preferences.dart';
import 'package:newclass/features/schedule/schedule_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

ScheduleData _term(int n) => ScheduleData(
  semester: '2025-2026-$n',
  timeModeId: '',
  weekdays: ScheduleData.weekdayNames,
  slots: ScheduleSlot.fallback,
  courses: const [
    Course(
      name: '课程甲',
      teacher: '测试教师',
      room: '合成教室',
      note: '课前阅读',
      day: 1,
      sections: [1, 2],
      weeks: [1, 2],
    ),
    Course(name: '课程乙', day: 2, sections: [3, 4], weeks: [1]),
    Course(name: '课程丙', day: 6, sections: [3, 4], weeks: [2]),
  ],
  notes: const [],
  fetchedAt: DateTime(2025, 9, n),
);

void main() {
  late SettingsStore store;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = SettingsStore(
      await SharedPreferences.getInstance(),
      FakeCredentialStore()..account = 'mock-account',
    );
    await store.load();
    await store.saveSchedule(_term(1));
    await store.setSemesterStart(DateTime(2025, 9, 1));
  });
  Future<void> pump(
    WidgetTester tester, {
    bool preferences = false,
    bool dark = false,
    int day = 1,
  }) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: store),
          Provider.value(
            value: ScheduleService(
              store: store,
              widgets: WidgetPublisher(enabled: false),
            ),
          ),
        ],
        child: MaterialApp(
          theme: dark ? ThemeData.dark() : null,
          home: preferences
              ? const SchedulePreferencesPage()
              : Scaffold(
                  body: ScheduleScreen(now: () => DateTime(2025, 9, day)),
                ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('历史只读切周不修改当前学期，切号后历史页立即失效', (tester) async {
    await store.saveSchedule(_term(2));
    final current = store.schedule;
    await pump(tester, preferences: true);
    await tester.tap(find.text('2025-2026-1'));
    await tester.pumpAndSettle();
    expect(find.textContaining('只读'), findsOneWidget);
    await tester.tap(find.byTooltip('下一周'));
    await tester.pumpAndSettle();
    expect(find.textContaining('课程丙'), findsOneWidget);
    expect(find.text('学期回顾'), findsOneWidget);
    expect(store.schedule, same(current));
    await store.updateAccount('other-mock');
    await tester.pumpAndSettle();
    expect(find.textContaining('课程丙'), findsNothing);
    expect(find.textContaining('存档已变更'), findsOneWidget);
  });

  testWidgets('保存夏季独立作息，拒绝错误或冲突时段', (tester) async {
    await pump(tester, preferences: true);
    await tester.tap(find.text('夏季'));
    await tester.pumpAndSettle();
    final first = find.byType(TextFormField).first;
    await tester.enterText(first, '10:20-09:10');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.textContaining('请填写有效时段'), findsOneWidget);
    await tester.enterText(first, '08:00-10:15');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.textContaining('时间不能重叠'), findsOneWidget);
    await tester.enterText(first, '08:15-09:55');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(store.schedulePreferences.mode, BellMode.summer);
    expect(store.schedule!.courses.first.timeRange, '08:15-09:55');
  });

  testWidgets('周五打开仍展示五个工作日，横滑周末时日期和课表同步', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 740));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pump(tester, day: 5);
    final pane = find.byKey(const ValueKey('week-days'));
    final dates = find.byKey(const ValueKey('week-dates'));
    final bounds = tester.getRect(dates);
    for (final weekday in ['周一', '周二', '周三', '周四', '周五']) {
      expect(bounds.contains(tester.getCenter(find.text(weekday))), isTrue);
    }
    expect(bounds.contains(tester.getCenter(find.text('周六'))), isFalse);
    final friday = find.descendant(of: dates, matching: find.text('5'));
    final circle = find
        .ancestor(of: friday, matching: find.byType(Container))
        .first;
    expect(
      (tester.widget<Container>(circle).decoration! as BoxDecoration).color,
      Theme.of(tester.element(friday)).colorScheme.primary,
    );
    await tester.drag(pane, const Offset(-185, 0));
    await tester.pumpAndSettle();
    expect(bounds.contains(tester.getCenter(find.text('周日'))), isTrue);
    expect(
      tester.widget<SingleChildScrollView>(dates).controller!.offset,
      tester.widget<SingleChildScrollView>(pane).controller!.offset,
    );
  });

  testWidgets('深色窄卡平衡四字课名、保留房号和完整地点语义', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final data = _term(1);
    await store.saveSchedule(
      ScheduleData.fromJson({
        ...data.toJson(),
        'courses': [
          data.courses[0]
              .copyWith(name: '线性代数', room: '教学楼 A302', colorValue: 0xFF135872)
              .toJson(),
          data.courses[1].copyWith(name: '计算机网络实验课程', room: '实验楼 403').toJson(),
        ],
      }),
    );
    await store.saveSchedulePreferences(
      const SchedulePreferences(opacity: .65),
    );
    await pump(tester, dark: true);
    final name = find.text('线性代数');
    final title = tester.widget<Text>(name);
    expect(tester.getSize(name).width, lessThan(title.style!.fontSize! * 3));
    expect(title.style!.color, const Color(0xFFBDEEFF));
    expect(tester.widget<Text>(find.text('A302')).semanticsLabel, '教学楼 A302');
    expect(find.textContaining('403'), findsOneWidget);
    expect(
      tester.widget<Text>(find.text('计算机网络实验课程')).maxLines,
      greaterThanOrEqualTo(3),
    );
    final material = tester.widget<Material>(
      find.ancestor(of: name, matching: find.byType(Material)).first,
    );
    expect(material.color, const Color(0xFF143C4C).withValues(alpha: .65));
    expect(store.schedule!.courses.first.room, '教学楼 A302');
  });

  testWidgets('休息区不新增、不调课，晚休后的落点命中最后一个时段', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 840));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await store.saveSchedulePreferences(
      const SchedulePreferences(teacher: true),
    );
    await pump(tester);
    final x = tester.getCenter(find.text('周三')).dx;
    final lunch = Offset(x, tester.getCenter(find.text('午休')).dy);
    final dinner = Offset(x, tester.getCenter(find.text('晚休')).dy);
    await tester.longPressAt(lunch);
    await tester.pumpAndSettle();
    expect(find.text('添加课程或活动'), findsNothing);
    Future<void> moveTo(Offset target) async {
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('课程甲')),
      );
      await tester.pump(const Duration(milliseconds: 650));
      await gesture.moveTo(target);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
    }

    await moveTo(dinner);
    expect(find.text('确认单次调课？'), findsNothing);
    expect(store.edits.isEmpty, isTrue);
    await moveTo(dinner + const Offset(0, 17));
    await tester.tap(find.text('确认调课'));
    await tester.pumpAndSettle();
    expect(store.schedule!.coursesFor(week: 1, day: 3).single.sections, [
      9,
      10,
    ]);
    await tester.longPressAt(lunch + const Offset(0, 17));
    await tester.pumpAndSettle();
    expect(find.text('添加课程或活动'), findsOneWidget);
    expect(find.text('第 5 节'), findsOneWidget);
    expect(find.text('第 6 节'), findsOneWidget);
  });

  testWidgets('长按调课至已有课程，取消不写，确认后可撤销', (tester) async {
    await pump(tester);
    Future<void> drag() async {
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('课程甲')),
      );
      await tester.pump(const Duration(milliseconds: 650));
      await gesture.moveTo(tester.getCenter(find.text('课程乙')));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('课程时间冲突'), findsOneWidget);
    }

    await drag();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(store.edits.isEmpty, isTrue);
    await drag();
    await tester.tap(find.text('仍然保存'));
    await tester.pumpAndSettle();
    expect(store.schedule!.coursesFor(week: 1, day: 2), hasLength(2));
    expect(store.schedule!.coursesFor(week: 2, day: 1), hasLength(1));
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(store.edits.isEmpty, isTrue);
    expect(find.text('课程甲'), findsOneWidget);
  });

  testWidgets('周末和字段偏好仅影响显示，日期浏览能临时定位到隐藏的周末', (tester) async {
    await store.saveSchedulePreferences(
      const SchedulePreferences(
        weekends: false,
        room: false,
        teacher: true,
        note: false,
      ),
    );
    await pump(tester);
    expect(find.text('周六'), findsNothing);
    expect(find.text('合成教室'), findsNothing);
    expect(find.text('课前阅读'), findsNothing);
    expect(find.text('测试教师'), findsOneWidget);
    await tester.tap(find.byTooltip('按日期浏览'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('13').last);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('第 2 周'), findsOneWidget);
    expect(find.text('课程丙'), findsOneWidget);
    expect(store.schedulePreferences.weekends, isFalse);
    expect(store.schedule!.courses.first.room, '合成教室');
  });
  testWidgets('窄屏拖至边缘会自动滚动到屏外日期', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pump(tester);
    final from = tester.getCenter(find.text('课程甲'));
    final gesture = await tester.startGesture(from);
    await tester.pump(const Duration(milliseconds: 650));
    final pane = find.byKey(const ValueKey('week-days'));
    final edge = tester.getRect(pane).right - 6;
    final days = tester.widget<SingleChildScrollView>(pane).controller!;
    expect(days.offset, 0);
    expect(days.position.maxScrollExtent, greaterThan(0));
    await gesture.moveTo(Offset(edge, from.dy));
    for (var i = 0; i < 120 && days.position.extentAfter > 0; i++) {
      await tester.pump(const Duration(milliseconds: 24));
    }
    expect(days.position.extentAfter, 0);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.textContaining('调至 9月7日 周日'), findsOneWidget);
    await tester.tap(find.text('确认调课'));
    await tester.pumpAndSettle();
    expect(store.schedule!.coursesFor(week: 1, day: 7).single.name, '课程甲');
    expect(tester.takeException(), isNull);
  });
  testWidgets('窄屏大字能显示周课表、撤销、教师和自定义作息', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.textScaleFactorTestValue = 1.8;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await store.saveSchedulePreferences(
      const SchedulePreferences(teacher: true),
    );
    await store.saveEdits(
      store.edits.hide(store.schedule!.courses.last.editId),
    );
    await pump(tester);
    expect(find.text('测试教师'), findsOneWidget);
    expect(find.byTooltip('撤销上次修改'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await pump(tester, preferences: true);
    await tester.ensureVisible(find.text('冬季'));
    await tester.tap(find.text('冬季'));
    await tester.pumpAndSettle();
    expect(find.byType(TextFormField), findsNWidgets(5));
    expect(tester.takeException(), isNull);
  });
}
