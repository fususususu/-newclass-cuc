import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/models/electricity_balance.dart';
import 'package:newclass/core/models/electricity_history.dart';
import 'package:newclass/core/models/room_ref.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/core/widgets/widget_options.dart';
import 'package:newclass/features/settings/widget_preferences.dart';
import 'package:newclass/features/settings/widget_settings_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('home_widget');
  const native = MethodChannel('newclass/native');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final saved = <String, Object?>{};
  final updates = <String>[];
  var installed = <int>[];
  var unavailable = false;
  setUp(() {
    saved.clear();
    updates.clear();
    installed = [20, 12];
    unavailable = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getInstalledWidgets') {
        if (unavailable) throw PlatformException(code: 'missing');
        return [
          for (final id in installed)
            {
              'widgetId': id,
              'androidClassName': '.widget.CombinedWidgetProvider',
            },
          {'widgetId': 101, 'androidClassName': 'other'},
        ];
      }
      final args = call.arguments as Map;
      if (call.method == 'getWidgetData') return saved[args['id']];
      if (call.method == 'saveWidgetData') {
        saved[args['id'] as String] = args['data'];
      }
      if (call.method == 'updateWidget') updates.add(args['android'] as String);
      return true;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(native, null);
  });

  test('registered providers and no unrecognized instances', () async {
    expect(CampusWidget.values.map((v) => v.provider).toSet(), {
      'TodayScheduleWidgetProvider',
      'ElectricityWidgetProvider',
      'CombinedWidgetProvider',
      'TasksWidgetProvider',
      'CountdownWidgetProvider',
      'NextClassWidgetProvider',
      'WeekScheduleWidgetProvider',
      'CampusWeatherWidgetProvider',
      'CampusCatWidgetProvider',
    });
    expect((await installedCampusWidgets()).map((i) => i.id), [12, 20]);
  });

  test(
    'legacy preferences, scoped overrides, reset and deletion are isolated',
    () async {
      saved.addAll({
        'widget_palette': 'dark',
        'widget_opacity': 40,
        'widget_show_tomorrow': false,
        'widget_style_v3': '{',
      });
      final global = await WidgetOptions.load(null);
      expect(global.opacity, 40);
      expect(global.palette, 'dark');
      expect(global.tomorrow, isFalse);
      global.font = 120;
      global.radius = 12;
      await global.save(null);
      const target = (id: 12, kind: CampusWidget.combined);
      final draft = await WidgetOptions.load(12);
      expect(draft.font, 120);
      draft
        ..font = 80
        ..mode = 'text'
        ..weather = false
        ..tasks = false
        ..trend = false
        ..opacity = 80;
      await draft.save(target);
      expect((await WidgetOptions.load(20)).weather, isTrue);
      expect((await WidgetOptions.load(12)).font, 80);
      expect((await WidgetOptions.load(12)).tasks, isFalse);
      expect((await WidgetOptions.load(12)).trend, isFalse);
      expect(saved['widget_opacity'], 40);
      saved['widget_opacity'] = 65;
      expect((await WidgetOptions.load(12)).opacity, 80);
      await draft.save(target, reset: true);
      expect((await WidgetOptions.load(12)).opacity, 65);
      expect((await WidgetOptions.load(12)).independent, isFalse);
      installed.remove(12);
      await expectLater(draft.save(target), throwsStateError);
      expect(updates, [
        'TodayScheduleWidgetProvider',
        'CombinedWidgetProvider',
        'CombinedWidgetProvider',
      ]);
    },
  );

  test(
    'image cancellation, bounded thumbnail, malformed data and defaults',
    () async {
      final options = WidgetOptions();
      messenger.setMockMethodCallHandler(native, (call) async => null);
      expect(await options.pickImage(), isFalse);
      expect(options.mode, 'card');
      messenger.setMockMethodCallHandler(
        native,
        (call) async => Uint8List(99000),
      );
      await expectLater(options.pickImage(), throwsFormatException);
      messenger.setMockMethodCallHandler(native, (call) async {
        expect(call.method, 'pickWidgetImage');
        return Uint8List.fromList([1, 2, 3]);
      });
      expect(await options.pickImage(), isTrue);
      await options.save(null);
      expect((await WidgetOptions.load(20)).image, [1, 2, 3]);
      saved['widget_style_v3'] = jsonEncode({
        'mode': 'image',
        'image': '&&',
        'font': 500,
        'radius': 9,
      });
      final reset = await WidgetOptions.load(20);
      expect(reset.mode, 'card');
      expect(reset.font, 130);
      expect(reset.radius, 23);
    },
  );

  test(
    'trend is limited to 12 changes from the same room and latest balance',
    () {
      RoomRef room(String id) => RoomRef(
        roomNo: id,
        roomName: id,
        buildName: '楼',
        floorName: '层',
        sysid: 's',
        areaid: 'a',
        districtid: 'd',
        buildid: 'b',
        floorid: 'f',
        roomid: id,
      );
      ElectricityBalance reading(int index, [String id = '101']) =>
          ElectricityBalance(
            degree: '${50 - index}',
            fetchedAt: DateTime(2026, 12, 1, index),
            room: room(id),
          );
      var history = const ElectricityHistory();
      for (var i = 0; i < 16; i++) {
        history = history.record(reading(i));
      }
      final data = ElectricityWidgetData.build(reading(15), history: history);
      expect(data['trend'], List.generate(12, (i) => 46 - i));
      expect(
        ElectricityWidgetData.build(
          reading(15, '102'),
          history: history,
        ).containsKey('trend'),
        isFalse,
      );
      expect(
        ElectricityWidgetData.build(
          reading(14),
          history: history,
        ).containsKey('trend'),
        isFalse,
      );
      expect(
        ElectricityWidgetData.build(
          null,
          history: history,
        ).containsKey('trend'),
        isFalse,
      );
    },
  );

  testWidgets(
    'existing entry opens page, edits one instance and restores inheritance',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: WidgetPreferences()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(String label) async {
        final findLabel = find.text(label).last;
        await tester.ensureVisible(findLabel);
        await tester.pumpAndSettle();
        await tester.tap(findLabel);
        await tester.pumpAndSettle();
      }

      await tap('更多组件与单独设置');
      expect(find.byType(WidgetSettingsPage), findsOneWidget);
      await tap('校园综合 #12');
      await tap('纯文字');
      await tap('保存');
      expect((await WidgetOptions.load(12)).mode, 'text');
      expect((await WidgetOptions.load(20)).mode, 'card');
      await tap('校园综合 #12');
      await tap('恢复跟随默认设置');
      expect((await WidgetOptions.load(12)).mode, 'card');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('missing launcher falls back to global editing and manual add', (
    tester,
  ) async {
    unavailable = true;
    await tester.pumpWidget(const MaterialApp(home: WidgetSettingsPage()));
    await tester.pumpAndSettle();
    expect(find.textContaining('暂时无法读取'), findsOneWidget);
    await tester.tap(find.text('下一节课'));
    await tester.pumpAndSettle();
    expect(find.textContaining('手动添加'), findsOneWidget);
    await tester.tap(find.text('默认外观与内容'));
    await tester.pumpAndSettle();
    expect(find.text('背景样式'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
