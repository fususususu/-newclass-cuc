import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/features/schedule/home_layout.dart';
import 'package:newclass/features/schedule/campus_cat.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/schedule/today_agenda.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    homeLayout.value = const HomeLayout();
  });
  tearDown(() => homeLayout.value = const HomeLayout());

  test('recover preferences with repeated and retired module keys', () async {
    SharedPreferences.setMockInitialValues({
      'home.modules.v1': <String>[
        '-weather',
        'weather',
        'retired',
        'power',
        'pickup',
        '-pickup',
      ],
    });
    final restored = HomeLayout.load(await SharedPreferences.getInstance());
    expect(restored.order.toSet(), HomeModule.values.toSet());
    expect(restored.order.length, HomeModule.values.length);
    expect(restored.visible.first, HomeModule.timer);
    expect(restored.hidden, {HomeModule.weather});
    expect(HomeModule.values.map((m) => m.label), isNot(contains('外卖柜')));
  });

  testWidgets('drag and toggle survive reload, reset restores defaults', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(builder: (_) => const HomeLayoutPage()),
              ),
              child: const Text('主页'),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tap('主页');
    expect(find.text('外卖柜'), findsNothing);
    expect(find.textContaining('仅控制首页卡片'), findsOneWidget);
    await tap('每日校园简报');
    await tap('校园天气');
    final handle = find.byType(ReorderableDragStartListener).first;
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await gesture.moveBy(const Offset(0, 12));
    await tester.pump();
    await gesture.moveBy(const Offset(0, 112));
    await tester.pumpAndSettle();
    await gesture.up();
    await tester.pumpAndSettle();
    await tap('保存');
    final prefs = await SharedPreferences.getInstance();
    final saved = HomeLayout.load(prefs);
    expect(saved.order.first, HomeModule.timer);
    expect(saved.hidden, contains(HomeModule.weather));
    expect(saved.hidden, contains(HomeModule.briefing));
    expect(prefs.getKeys(), {'home.modules.v1'});
    await tap('主页');
    await tap('恢复默认');
    await tap('保存');
    expect(HomeLayout.load(prefs).visible, const HomeLayout().visible);
    expect(homeLayout.value.visible.first, HomeModule.weather);
    expect(
      homeLayout.value.visible.where((module) => module == HomeModule.weather),
      hasLength(1),
    );
  });

  test('campus scenes respect classes, late evenings and vacations', () {
    CatScene scene(int hour, int minute, {bool vacation = false}) {
      final now = DateTime(2026, 12, 14, hour, minute);
      final agenda = TodayAgenda(
        now: now,
        semesterStart: DateTime(2026, 12, 14),
        schedule: ScheduleData(
          semester: '2026-2027-1',
          timeModeId: 'demo',
          weekdays: ScheduleData.weekdayNames,
          slots: const [],
          courses: const [
            Course(
              name: '课程',
              day: 1,
              sections: [1, 2],
              weeks: [1],
              timeRange: '08:00-09:40',
            ),
          ],
          notes: const [],
          fetchedAt: now,
        ),
      );
      return CatScene.forDay(now, agenda, vacation: vacation);
    }

    expect(scene(6, 59), CatScene.stretch);
    expect(scene(7, 0), CatScene.bag);
    expect(scene(7, 40), CatScene.bag);
    expect(scene(12, 15), CatScene.meal);
    expect(scene(14, 0), CatScene.study);
    expect(scene(20, 59), CatScene.study);
    expect(scene(21, 0), CatScene.night);
    expect(scene(8, 0, vacation: true), CatScene.reading);
    expect(scene(9, 30), CatScene.desk);
    expect(scene(10, 0), CatScene.asleep);
    expect(scene(12, 0, vacation: true), CatScene.vacation);
    expect(scene(21, 30), CatScene.night);
  });

  testWidgets('reduced motion, large text and every cat painter', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            disableAnimations: true,
            textScaler: TextScaler.linear(1.5),
          ),
          child: Wrap(
            children: [for (final scene in CatScene.values) CampusCat(scene)],
          ),
        ),
      ),
    );
    expect(find.byType(CampusCat), findsNWidgets(CatScene.values.length));
    expect(
      find.descendant(
        of: find.byType(CampusCat),
        matching: find.byType(AnimatedSwitcher),
      ),
      findsNothing,
    );
  });
}
