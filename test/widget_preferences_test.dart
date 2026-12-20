import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/features/settings/widget_preferences.dart';

void main() {
  testWidgets(
    'widget preferences refresh every provider and survive reopening',
    (tester) async {
      const channel = MethodChannel('home_widget');
      final messenger = tester.binding.defaultBinaryMessenger;
      final saved = <String, dynamic>{};
      final refreshed = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments as Map;
        if (call.method == 'getWidgetData') return saved[args['id']];
        if (call.method == 'saveWidgetData') {
          saved[args['id'] as String] = args['data'];
        }
        if (call.method == 'updateWidget') {
          refreshed.add(args['android'] as String);
        }
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      Future<void> show() async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(1.4)),
                child: const SingleChildScrollView(child: WidgetPreferences()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await show();
      await tap(find.widgetWithText(ChoiceChip, '薄荷'));
      await tap(find.byType(Slider));
      await tap(find.text('自动切换到明日课表'));
      expect(saved['widget_palette'], 'mint');
      expect(saved['widget_opacity'], 50);
      expect(saved['widget_show_tomorrow'], false);
      for (final provider in [
        'TodayScheduleWidgetProvider',
        'ElectricityWidgetProvider',
        'CombinedWidgetProvider',
      ]) {
        expect(refreshed.where((p) => p == provider), hasLength(3));
      }
      bool enabled(String label) => tester
          .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, label))
          .value;
      expect(enabled('秒级倒计时'), isFalse);
      await tap(find.text('秒级倒计时'));
      expect(saved['widget_countdown_seconds'], true);
      expect(
        refreshed.where((p) => p == 'TodayScheduleWidgetProvider'),
        hasLength(4),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await show();
      expect(tester.widget<Slider>(find.byType(Slider)).value, 50);
      expect(enabled('自动切换到明日课表'), isFalse);
      expect(enabled('秒级倒计时'), isTrue);
      await tap(find.text('秒级倒计时'));
      expect(saved['widget_countdown_seconds'], false);
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '薄荷'))
            .selected,
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
