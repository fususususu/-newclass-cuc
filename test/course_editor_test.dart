import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/data/schedule_service.dart';
import 'package:newclass/features/schedule/schedule_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

void main() {
  testWidgets(
    'empty schedule supports adding, moving, restoring and deleting from the grid',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final store = SettingsStore(
        await SharedPreferences.getInstance(),
        FakeCredentialStore(),
      );
      await store.load();
      final service = ScheduleService(
        store: store,
        widgets: WidgetPublisher(enabled: false),
      );
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: store),
            Provider.value(value: service),
          ],
          child: const MaterialApp(home: Scaffold(body: ScheduleScreen())),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      Future<void> text(String s) => tap(find.text(s));
      await tap(find.byTooltip('课表工具'));
      await text('添加课程或活动');
      await text('保存');
      expect(find.text('请填写名称'), findsOneWidget);
      await text('自习');
      await tester.enterText(find.byType(TextFormField).last, '复习');
      for (final color in ['绿色', '青色']) {
        await tap(find.byTooltip(color));
        final button = find.ancestor(
          of: find.byTooltip(color),
          matching: find.byType(IconButton),
        );
        expect(tester.widget<IconButton>(button).isSelected, isTrue);
      }
      await text('保存');
      final c = store.schedule!.courses.single;
      expect(c.weeks, [store.currentWeek(DateTime.now())]);
      expect(c.note, '复习');
      expect(c.colorValue, 0xFF135872);
      await text('自习');
      await text('单次调课');
      await tester.enterText(find.byType(TextFormField).at(2), '图书馆');
      await text('保存');
      expect(store.schedule!.courses.single.room, '图书馆');
      await text('调 · 自习');
      await text('撤销本次调课');
      expect(store.schedule!.courses.single.room, isEmpty);
      await text('自习');
      await text('隐藏');
      await text('确定');
      expect(store.schedule!.courses, isEmpty);
      await tap(find.byTooltip('课表工具'));
      await text('恢复隐藏');
      await text('自习');
      expect(store.schedule!.courses.single.note, '复习');
      await text('自习');
      await store.saveEdits(store.edits.update(null, c.copyWith(name: '读书会')));
      await tester.pumpAndSettle();
      expect(find.text('课表已更新，请重新打开'), findsOneWidget);
      await tap(find.byType(CloseButton));
      await text('读书会');
      await text('删除');
      await text('确定');
      expect(store.edits.isEmpty, isTrue);
      expect(tester.takeException(), isNull);
    },
  );
}
