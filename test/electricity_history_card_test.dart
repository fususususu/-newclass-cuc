import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/models/electricity_balance.dart';
import 'package:newclass/core/models/electricity_history.dart';
import 'package:newclass/core/models/room_ref.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/data/electricity_api.dart';
import 'package:newclass/data/electricity_service.dart';
import 'package:newclass/features/electricity/electricity_screen.dart';
import 'package:newclass/features/electricity/widgets/electricity_history_card.dart';
import 'package:newclass/features/electricity/widgets/electricity_step_chart.dart';
import 'package:newclass/theme/app_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _PowerService extends Fake implements ElectricityService {
  _PowerService(this.store);
  @override
  final _Store store;
  int calls = 0;

  @override
  Future<ElectricityBalance> refresh() async {
    if (++calls == 1) throw const ElectricityNetworkException('网络连接失败');
    return store.sample(18, '12');
  }
}

class _Store extends SettingsStore {
  _Store(SharedPreferences prefs) : super(prefs, SecureCredentialStore());

  ElectricityBalance sample(int hour, String value) {
    final result = ElectricityBalance(
      room: _room,
      fetchedAt: DateTime(2026, 12, 14, hour),
      degree: value,
    );
    balance = result;
    electricityHistory = electricityHistory.record(result);
    notifyListeners();
    return result;
  }
}

const _room = RoomRef(
  roomNo: '301',
  sysid: 's',
  areaid: 'a',
  districtid: 'd',
  buildid: 'b',
  floorid: '3',
  roomid: 'r',
  roomName: '301',
  buildName: '示例楼',
  floorName: '3层',
);
final _now = DateTime(2026, 12, 14, 20);
ElectricityHistory _sample() {
  var history = const ElectricityHistory();
  var value = 70.0;
  void record(int daysAgo, int hour) {
    final time = DateTime(2026, 12, 14 - daysAgo, hour);
    history = history.record(
      ElectricityBalance(degree: '$value', fetchedAt: time, room: _room),
    );
  }

  for (var day = 29; day >= 0; day--) {
    if (day == 15 || day == 16) continue;
    value -= 2 + day % 4 * 0.5;
    record(day, 8);
    if (day == 3 || day == 18) value += 30;
    record(day, 18);
  }
  return history;
}

Future<void> _render(
  WidgetTester tester,
  ElectricityHistory history, {
  DateTime? now,
  double width = 390,
  bool dark = false,
  double scale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 800);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      theme: dark ? AppTheme.dark() : AppTheme.light(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: RepaintBoundary(
            key: const ValueKey('preview'),
            child: ColoredBox(
              color: (dark ? AppTheme.dark() : AppTheme.light())
                  .colorScheme
                  .surface,
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: MediaQuery.withClampedTextScaling(
                  minScaleFactor: scale,
                  maxScaleFactor: scale,
                  child: ElectricityHistoryCard(
                    history: history,
                    now: now ?? _now,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _capture(WidgetTester tester, String name) async {
  if (Platform.environment['REVIEW_CJK'] == null) return;
  final frame = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('preview')),
  );
  await tester.runAsync(() async {
    final image = await frame.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final file = File('build/electricity-preview/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final cjk = Platform.environment['REVIEW_CJK'];
  if (cjk != null) {
    setUpAll(() async {
      final fonts = Platform.environment['REVIEW_FONTS'];
      for (final entry in {
        'Roboto': cjk,
        if (fonts != null) 'MaterialIcons': '$fonts/MaterialIcons-Regular.otf',
      }.entries) {
        final loader = FontLoader(entry.key)
          ..addFont(File(entry.value).readAsBytes().then(ByteData.sublistView));
        await loader.load();
      }
    });
  }

  testWidgets(
    'cached data remains on error, retry and provider updates keep separate timestamps',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = _Store(await SharedPreferences.getInstance())
        ..roomNo = _room.roomNo
        ..resolvedRoom = _room
        ..sample(9, '14')
        ..sample(12, '12');
      final service = _PowerService(store);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<SettingsStore>(create: (_) => store),
            Provider<ElectricityService>.value(value: service),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const ElectricityScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('网络连接失败'), findsOneWidget);
      expect(find.text('12'), findsOneWidget);
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(service.calls, 2);
      expect(find.text('重试'), findsNothing);
      expect(
        find.textContaining(RegExp(r'最近查询 .*18:00\n最近发现变化 .*12:00')),
        findsOneWidget,
      );
      store.sample(19, '11');
      await tester.pump();
      expect(find.text('11'), findsOneWidget);
      expect(
        find.textContaining(RegExp(r'最近查询 .*19:00\n最近发现变化 .*19:00')),
        findsOneWidget,
      );
    },
  );

  for (final dark in [false, true]) {
    final mode = dark ? 'dark' : 'light';
    testWidgets(
      'switch 7 and 30 days, inspect gaps and same-day charges in $mode mode',
      (tester) async {
        await _render(tester, _sample(), dark: dark);
        expect(find.byType(ElectricityStepChart), findsOneWidget);
        expect(find.textContaining('延迟十几个小时'), findsOneWidget);
        expect(find.text('日均用电'), findsOneWidget);
        expect(find.text('近 7 天估算'), findsOneWidget);
        expect(find.text('预计剩余'), findsOneWidget);
        expect(find.text('疑似充值'), findsOneWidget);
        expect(find.text('查看全部 7 天'), findsOneWidget);
        await _capture(tester, '7-$mode');
        await tester.tap(find.text('30 天'));
        await tester.pumpAndSettle();
        expect(find.text('查看全部 27 天'), findsOneWidget);
        await _capture(tester, '30-$mode');
        await tester.ensureVisible(find.text('查看全部 27 天'));
        await tester.tap(find.text('查看全部 27 天'));
        await tester.pumpAndSettle();
        expect(find.text('跨日缺测'), findsOneWidget);
        expect(find.text('疑似充值 +30.00 度'), findsNWidgets(2));
        expect(find.text('−3.50 度'), findsWidgets);
        await tester.tap(find.text('7 天'));
        await tester.pumpAndSettle();
        expect(find.text('跨日缺测'), findsNothing);
        expect(find.text('查看全部 7 天'), findsOneWidget);
      },
    );
  }

  testWidgets('empty and stale readings do not show a prediction', (
    tester,
  ) async {
    await _render(tester, const ElectricityHistory());
    expect(find.textContaining('样本不足'), findsOneWidget);
    expect(find.byType(ElectricityStepChart), findsNothing);
    await _render(tester, _sample(), now: _now.add(const Duration(days: 2)));
    expect(find.textContaining('过旧'), findsOneWidget);
    expect(find.text('预计剩余'), findsNothing);
  });

  testWidgets(
    'large text on narrow screens keeps recharge information legible',
    (tester) async {
      await _render(tester, _sample(), width: 320, scale: 1.4);
      await tester.ensureVisible(find.text('查看全部 7 天'));
      await tester.tap(find.text('查看全部 7 天'));
      await tester.pumpAndSettle();
      expect(find.text('疑似充值 +30.00 度'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
