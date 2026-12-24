import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/app.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/data/schedule_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('tab switch completes in one frame, hidden pages offstage', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = SettingsStore(prefs, FakeCredentialStore());
    await store.load();
    await store.saveSetup(account: 'testuser', password: 'secret');
    final widgets = WidgetPublisher(enabled: false);
    await tester.pumpWidget(
      NewClassApp(
        store: store,
        scheduleService: ScheduleService(store: store, widgets: widgets),
        widgets: widgets,
        enablePlatformServices: false,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    Finder tab(String name) => find.byKey(ValueKey('main-$name'));
    final elementsBefore = tester.allElements.length;

    // Waiting on Today must not trigger background builds of unvisited tabs.
    await tester.pump(const Duration(seconds: 13));
    await tester.pumpAndSettle();
    expect(find.text('教务账号', skipOffstage: false), findsNothing);
    expect(find.text('课程统计', skipOffstage: false), findsNothing);

    // 切页无转场动画组件：点按一帧后指示器即到位。
    for (final name in ['week', 'study', 'campus', 'settings', 'today']) {
      await tester.tap(tab(name));
      await tester.pump();
      final indicator = find.byKey(const ValueKey('main-indicator'));
      expect(
        tester.getCenter(indicator).dx,
        closeTo(tester.getCenter(tab(name)).dx, 0.5),
        reason: 'switch to $name indicator in one frame',
      );
    }

    // 隐藏页 Offstage 不参与绘制和语义树。
    final offstages = tester
        .widgetList<Offstage>(find.byType(Offstage, skipOffstage: false))
        .where((o) => o.offstage)
        .length;
    expect(offstages, greaterThanOrEqualTo(3));

    // 指示器即时到位（无滑动动画）。
    await tester.tap(tab('settings'));
    await tester.pump();
    final indicator = find.byKey(const ValueKey('main-indicator'));
    expect(
      tester.getCenter(indicator).dx,
      closeTo(tester.getCenter(tab('settings')).dx, 0.5),
    );

    // 量化：访问全部页后的元素总数（供回归对比，非硬阈值）。
    // ignore: avoid_print
    print(
      'tab-switch elements before=$elementsBefore '
      'after=${tester.allElements.length}',
    );
  });
}
