import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/data/schedule_service.dart';
import 'package:newclass/features/schedule/lesson_countdown.dart';
import 'package:newclass/features/schedule/schedule_layout.dart';
import 'package:newclass/features/schedule/schedule_screen.dart';
import 'package:newclass/features/schedule/schedule_tools.dart'
    show CourseActions;
import 'package:newclass/theme/app_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

void main() {
  late DateTime now;
  const sunday = Course(
    name: '数学',
    day: 7,
    sections: [1, 2],
    weeks: [1],
    timeRange: '08:00-09:40',
    note: '带计算器',
    colorValue: 0xffef6c00,
  );
  const monday = Course(
    name: '数学',
    day: 1,
    sections: [1, 2],
    weeks: [2],
    timeRange: '08:30-10:00',
  );
  Future<void> pumpSchedule(
    WidgetTester tester,
    List<Course>? courses, {
    bool today = true,
    ThemeData? theme,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore(
      await SharedPreferences.getInstance(),
      FakeCredentialStore(),
    );
    if (courses != null) {
      await store.saveSchedule(
        ScheduleData(
          semester: '2026-2027-1',
          timeModeId: 'test',
          weekdays: ScheduleData.weekdayNames,
          slots: const [],
          courses: courses,
          notes: const [],
          fetchedAt: now,
        ),
      );
      await store.setSemesterStart(DateTime(2026, 12, 7));
    }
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
          theme: theme ?? AppTheme.light(),
          home: Scaffold(
            body: ScheduleScreen(showToday: today, now: () => now),
          ),
        ),
      ),
    );
  }

  testWidgets('清晨冷启动后首页与开屏问候保持一致', (tester) async {
    now = DateTime(2026, 12, 13, 5, 32);
    await pumpSchedule(tester, [sunday]);
    await tester.pumpAndSettle();
    expect(find.text('早上好！'), findsOneWidget);
    expect(find.text('凌晨好！'), findsNothing);
  });

  testWidgets('最后一节下课后显示湖景和明日首课，跨周详情正确、傍晚换夜景', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 745));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    now = DateTime(2026, 12, 13, 17, 12);
    await pumpSchedule(tester, [
      sunday.copyWith(name: '中国近现代史纲要', timeRange: '14:00-15:40'),
      monday.copyWith(name: '高等数学', timeRange: '08:20-10:00'),
      monday.copyWith(name: '大学英语', sections: [7, 8], timeRange: '15:50-17:30'),
    ]);
    await tester.pumpAndSettle();
    final summary = find.byType(CampusDaySummary);
    String scene() => tester
        .widgetList<DecoratedBox>(
          find.descendant(of: summary, matching: find.byType(DecoratedBox)),
        )
        .map((box) => box.decoration)
        .whereType<BoxDecoration>()
        .map((d) => d.image?.image)
        .whereType<ResizeImage>()
        .map((r) => r.imageProvider)
        .whereType<AssetImage>()
        .single
        .assetName;
    expect(find.text('今日课程已全部结束'), findsOneWidget);
    expect(scene(), 'assets/xiehe_day.webp');
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await tester.tap(find.text('明日首课  08:20'));
    await tester.pumpAndSettle();
    expect(tester.widget<CourseActions>(find.byType(CourseActions)).week, 2);
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    now = DateTime(2026, 12, 13, 18);
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(scene(), 'assets/xiehe_night.webp');
    expect(find.text('明日课表'), findsOneWidget);
    expect(find.text('今日回顾'), findsOneWidget);
  });

  testWidgets('主卡跟随配色，浅端倒计时和深端正文对白字有足够对比度', (tester) async {
    await tester.binding.setSurfaceSize(const Size(414, 896));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    now = DateTime(2026, 12, 13, 7, 42);
    final starts = <Color>{};
    for (final theme in [
      AppTheme.light(),
      AppTheme.dark(),
      AppTheme.light('mint'),
      AppTheme.dark('mint'),
    ]) {
      await pumpSchedule(tester, [sunday], theme: theme);
      await tester.pumpAndSettle();
      final timer = find.text('18 分钟后上课');
      final background = find.descendant(
        of: find.byType(LessonCountdown),
        matching: find.byType(Container),
      );
      final lake = tester
          .widgetList<Container>(background)
          .firstWhere(
            (c) => c.color != null && c.foregroundDecoration is BoxDecoration,
          );
      final sky = lake.color!;
      final shade =
          (lake.foregroundDecoration! as BoxDecoration).gradient!
              as LinearGradient;
      final overlay = tester
          .widgetList<DecoratedBox>(
            find.ancestor(of: timer, matching: find.byType(DecoratedBox)),
          )
          .map((box) => box.decoration)
          .whereType<ShapeDecoration>()
          .first
          .color!;
      double contrast(Color background) =>
          1.05 / (background.computeLuminance() + .05);
      expect(
        contrast(Color.alphaBlend(shade.colors.first, sky)),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(Color.alphaBlend(overlay, sky)),
        greaterThanOrEqualTo(4.5),
      );
      starts.add(sky);
    }
    expect(starts, hasLength(4));
  });

  testWidgets(
    'minute boundary, resume and realigned timer update the same lesson',
    (tester) async {
      now = DateTime(2026, 12, 13, 7, 59, 59, 500);
      await pumpSchedule(tester, [sunday, monday]);
      expect(find.text('1 分钟后上课'), findsOneWidget);
      expect(find.text('数学'), findsOneWidget);
      expect(find.text('今天还有 1 节课'), findsOneWidget);
      expect(find.text('共 1 节课'), findsOneWidget);
      expect(find.text('带计算器'), findsNothing);
      await tester.tap(find.byTooltip('展开课程信息'));
      await tester.pump();
      expect(find.text('带计算器'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      await tester.pump(const Duration(milliseconds: 499));
      expect(find.text('1 分钟后上课'), findsOneWidget);
      now = DateTime(2026, 12, 13, 8);
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.text('1 小时 40 分钟后下课'), findsOneWidget);
      final indicator = find.byType(LinearProgressIndicator);
      expect(tester.widget<LinearProgressIndicator>(indicator).value, 0);
      expect(
        tester.widget<LinearProgressIndicator>(indicator).color,
        Colors.white,
      );
      expect(find.text('带计算器'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Container &&
              widget.decoration is BoxDecoration &&
              (widget.decoration! as BoxDecoration).color ==
                  scheduleCourseAccent(sunday, dark: false),
        ),
        findsOneWidget,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      now = DateTime(2026, 12, 13, 8, 50, 58);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(tester.widget<LinearProgressIndicator>(indicator).value, .5);
      expect(find.text('50 分钟后下课'), findsOneWidget);
      now = DateTime(2026, 12, 13, 8, 51);
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('49 分钟后下课'), findsOneWidget);
      now = DateTime(2026, 12, 13, 9, 40);
      await tester.pump(const Duration(minutes: 1));
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.byType(CampusDaySummary), findsOneWidget);
      expect(find.text('今日回顾'), findsOneWidget);
      expect(find.text('明日课表'), findsOneWidget);
      expect(find.text('明天有早八'), findsOneWidget);
    },
  );

  testWidgets(
    'review and Monday preview open the correct week for identical names',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 740));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      now = DateTime(2026, 12, 13, 23, 59, 59);
      await pumpSchedule(tester, [sunday, monday]);
      await tester.pumpAndSettle();
      expect(find.text('数学'), findsOneWidget);
      expect(find.text('明日 · 数学'), findsOneWidget);
      for (final (label, week) in [('数学', 1), ('明日 · 数学', 2)]) {
        final title = find.text(label);
        await tester.ensureVisible(title);
        await tester.pumpAndSettle();
        await tester.tap(title);
        await tester.pumpAndSettle();
        expect(
          tester.widget<CourseActions>(find.byType(CourseActions)).week,
          week,
        );
        await tester.tap(find.byType(CloseButton));
        await tester.pumpAndSettle();
      }
      now = DateTime(2026, 12, 14);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('12月14日 周一 · 第 2 周'), findsOneWidget);
      expect(find.text('数学'), findsOneWidget);
      expect(find.text('明日 · 数学'), findsNothing);
      expect(find.text('今日回顾'), findsNothing);
    },
  );

  testWidgets(
    'rest day points past an empty tomorrow, and stops at semester end',
    (tester) async {
      now = DateTime(2026, 12, 11);
      await pumpSchedule(tester, [monday]);
      expect(find.byType(CampusDaySummary), findsOneWidget);
      expect(find.text('今天没有课程'), findsOneWidget);
      expect(find.text('明天没有课程'), findsOneWidget);
      expect(find.text('下次有课 · 12月14日 周一'), findsOneWidget);
      now = DateTime(2026, 12, 21);
      await tester.pump(const Duration(minutes: 1));
      expect(find.byType(CampusDaySummary), findsOneWidget);
      expect(find.text('本学期已结束'), findsOneWidget);
      expect(find.text('数学'), findsNothing);
      expect(find.text('明日课表'), findsNothing);
      expect(find.text('12月21日 周一'), findsOneWidget);
    },
  );

  testWidgets(
    'missing times keep today first and avoid false early or finished claims',
    (tester) async {
      now = DateTime(2026, 12, 13, 22);
      await pumpSchedule(tester, [
        sunday.copyWith(timeRange: ''),
        monday.copyWith(timeRange: ''),
      ]);
      expect(find.byType(CampusDaySummary), findsOneWidget);
      expect(find.text('早八时间待确认'), findsOneWidget);
      expect(find.text('今日回顾'), findsNothing);
      expect(find.text('今日课程已全部结束'), findsNothing);
      expect(find.textContaining('后上课'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(
        tester.getTopLeft(find.text('数学')).dy,
        lessThan(tester.getTopLeft(find.text('明日课表')).dy),
      );
    },
  );

  for (final today in [true, false]) {
    testWidgets('schedule tools available before sync (today: $today)', (
      tester,
    ) async {
      now = DateTime(2026, 12, 14);
      await pumpSchedule(tester, null, today: today);
      expect(find.byTooltip('课表工具'), findsOneWidget);
      expect(find.byTooltip('同步课表'), findsOneWidget);
      expect(find.text('尚未同步课表'), findsOneWidget);
      expect(find.text('今天没有课程'), findsNothing);
    });
  }
}
