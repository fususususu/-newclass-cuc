import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/features/launch/opening_settings.dart';
import 'package:newclass/features/launch/orbit_opening.dart';
import 'package:newclass/features/launch/orbit_period.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('本地 24 小时无间断，七个时段各用一张本地星空图', () async {
    final hits = <OrbitPeriod>{};
    for (int i = 0; i < 1440; i++) {
      final t = DateTime(2026, 12, 28, 0, i);
      final p = OrbitPeriod.at(t);
      expect(
        OrbitPeriod.values
            .where((v) => t.hour >= v.startHour && t.hour < v.endHour)
            .single,
        p,
      );
      hits.add(p);
    }
    expect(hits.length, 7);
    expect(hits.map((p) => p.image).toSet(), hasLength(7));
    for (final p in hits) {
      final data = await rootBundle.load(p.image);
      expect(data.lengthInBytes, inInclusiveRange(50000, 500000));
    }
  });

  test('快捷入口跳过，平台接口缺失仍能启动', () async {
    const channel = MethodChannel('newclass/native');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'directLaunch',
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    expect(await skipDirectLaunch(), isTrue);
    messenger.setMockMethodCallHandler(channel, null);
    expect(await skipDirectLaunch(), isFalse);
  });

  Future<void> mount(WidgetTester tester, {bool motionOff = false}) async {
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(disableAnimations: motionOff),
        child: OrbitBootstrap(
          app: Future.value(
            const MaterialApp(home: Scaffold(body: Text('今日课表'))),
          ),
          period: OrbitPeriod.night,
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('开屏不阻塞主页准备，2.8 秒自动结束，恢复不重播', (tester) async {
    await mount(tester);
    expect(find.byType(OrbitOpening), findsOneWidget);
    expect(find.text('今日课表'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1500));
    expect(find.text('协和'), findsOneWidget);
    await tester.pump(orbitDuration);
    await tester.pump();
    expect(find.byType(OrbitOpening), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.byType(OrbitOpening), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('轻触立即跳过，不会触发下层页面操作', (tester) async {
    await mount(tester);
    await tester.tapAt(const Offset(100, 200));
    await tester.pump();
    expect(find.byType(OrbitOpening), findsNothing);
    expect(find.text('今日课表'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(tester.takeException(), isNull);
  });
  testWidgets('系统关闭动画时直接进入，等待本地缓存时也能跳过', (tester) async {
    await mount(tester, motionOff: true);
    expect(find.byType(OrbitOpening), findsNothing);
    final ready = Completer<Widget>();
    await tester.pumpWidget(
      OrbitBootstrap(app: ready.future, period: OrbitPeriod.dusk),
    );
    await tester.tapAt(const Offset(100, 100));
    await tester.pump();
    expect(find.byType(OrbitOpening), findsNothing);
    ready.complete(const MaterialApp(home: Text('已就绪')));
    await tester.pumpAndSettle();
    expect(find.text('已就绪'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('设置页可关闭，七时段预览不会写回当前时段', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const MaterialApp(home: OpeningSettingsPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(await orbitEnabled(), isFalse);
    final current = find.ancestor(
      of: find.textContaining('·  当前'),
      matching: find.byType(Stack),
    ).first;
    final preview = find.descendant(of: current, matching: find.byType(InkWell));
    await tester.ensureVisible(preview);
    await tester.tap(preview);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(OrbitOpening), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.byType(OrbitOpening), findsNothing);
    expect(await orbitEnabled(), isFalse);
    expect(tester.takeException(), isNull);
  });
}
