import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/data/schedule_api.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/data/schedule_service.dart';
import 'package:newclass/features/schedule/schedule_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

class _MaintenanceApi extends ScheduleApi {
  @override
  Future<CaptchaChallenge> fetchCaptcha({bool retryDead = false}) async =>
      throw const ScheduleMaintenanceException();
}

void main() {
  final sunday = DateTime(2026, 12, 13, 23, 59, 50);
  final monday = DateTime(2026, 12, 14, 0, 0, 10);
  late DateTime now;

  Future<void> pumpSchedule(WidgetTester tester, {bool today = false}) async {
    now = sunday;
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = SettingsStore(prefs, FakeCredentialStore());
    await store.saveSchedule(
      ScheduleData(
        semester: '2026-2027-1',
        timeModeId: 'test',
        weekdays: ScheduleData.weekdayNames,
        slots: const [],
        courses: const [
          Course(name: '周日课程', day: 7, sections: [1, 2], weeks: [14]),
          Course(name: '周一课程', day: 1, sections: [1, 2], weeks: [15]),
        ],
        notes: const [],
        fetchedAt: sunday,
      ),
    );
    await store.setSemesterStart(DateTime(2026, 9, 7));
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: store),
          Provider.value(
            value: ScheduleService(
              apiFactory: _MaintenanceApi.new,
              store: store,
              widgets: WidgetPublisher(enabled: false),
              clock: () => DateTime.utc(
                now.year,
                now.month,
                now.day,
                now.hour - 8,
                now.minute,
              ),
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: ScheduleScreen(showToday: today, now: () => now),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> resumeOnMonday(WidgetTester tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    now = monday;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
  }

  testWidgets('today refreshes on resume before the next minute tick', (
    tester,
  ) async {
    await pumpSchedule(tester, today: true);
    expect(find.text('12月13日 周日 · 第 14 周'), findsOneWidget);
    expect(find.text('周日课程'), findsOneWidget);

    await resumeOnMonday(tester);
    expect(find.text('12月14日 周一 · 第 15 周'), findsOneWidget);
    expect(find.text('周一课程'), findsOneWidget);
    expect(find.text('周日课程'), findsNothing);
  });

  testWidgets(
    'manual sync during maintenance shows a notice and keeps the local week',
    (tester) async {
      await pumpSchedule(tester, today: true);
      await resumeOnMonday(tester);
      await tester.tap(find.byTooltip('同步课表'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining(const ScheduleMaintenanceException().message),
        findsOneWidget,
      );
      expect(find.text('周一课程'), findsOneWidget);
      expect(find.text('周日课程'), findsNothing);
      expect(find.byTooltip('同步课表'), findsOneWidget);
      expect(find.text('同步失败，请稍后重试'), findsNothing);
    },
  );

  testWidgets('the current week follows Monday on resume', (tester) async {
    await pumpSchedule(tester);
    expect(find.text('第 14 周'), findsOneWidget);
    await resumeOnMonday(tester);
    expect(find.text('第 15 周'), findsOneWidget);
    expect(find.text('12月14日 – 12月20日'), findsOneWidget);
    expect(find.text('周一课程'), findsOneWidget);
    expect(find.text('周日课程'), findsNothing);
  });

  testWidgets('a manually selected week survives resume and the next tick', (
    tester,
  ) async {
    await pumpSchedule(tester);
    await tester.tap(find.byTooltip('上一周'));
    await tester.pumpAndSettle();
    expect(find.text('第 13 周'), findsOneWidget);
    await resumeOnMonday(tester);
    expect(find.text('第 13 周'), findsOneWidget);
    await tester.pump(const Duration(minutes: 1));
    expect(find.text('第 13 周'), findsOneWidget);
  });

  testWidgets('silent refresh after resume keeps a valid manual selection', (
    tester,
  ) async {
    await pumpSchedule(tester);
    final store = tester
        .element(find.byType(ScheduleScreen))
        .read<SettingsStore>();
    await tester.tap(find.byTooltip('上一周'));
    await tester.pumpAndSettle();
    await resumeOnMonday(tester);
    await store.saveSchedule(ScheduleData.fromJson(store.schedule!.toJson()));
    await tester.pumpAndSettle();
    expect(find.text('第 13 周'), findsOneWidget);
  });

  testWidgets('return to this week reads the clock at tap time', (
    tester,
  ) async {
    await pumpSchedule(tester);
    await tester.tap(find.text('第 14 周'));
    await tester.pumpAndSettle();
    now = monday;
    await tester.tap(find.text('回到本周'));
    await tester.pumpAndSettle();
    expect(find.text('第 15 周'), findsOneWidget);
  });

  testWidgets('the foreground timer still follows the current week', (
    tester,
  ) async {
    await pumpSchedule(tester);
    now = monday;
    await tester.pump(const Duration(minutes: 1));
    expect(find.text('第 15 周'), findsOneWidget);
  });
}
