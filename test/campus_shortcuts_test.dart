import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/models/electricity_balance.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/features/campus/campus_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

const _channel = MethodChannel('newclass/native');

Future<void> _pumpCampus(WidgetTester tester, CampusTab tab) async {
  SharedPreferences.setMockInitialValues({});
  final store =
      SettingsStore(
          await SharedPreferences.getInstance(),
          FakeCredentialStore(),
        )
        ..balance = ElectricityBalance(
          degree: '26.5',
          fetchedAt: DateTime(2026, 12, 14, 8, 30),
        );
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: store,
      child: MaterialApp(
        home: Scaffold(
          body: CampusScreen(tab: tab, onSelected: (_) {}, active: true),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final (target, label) in [('pinduoduo', '拼多多'), ('taobao', '淘宝')]) {
    testWidgets('pin $target requests confirmation without claiming success', (
      tester,
    ) async {
      final calls = <MethodCall>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_channel, (call) async {
        calls.add(call);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
      await _pumpCampus(tester, CampusTab.identity);
      await tester.tap(find.text('添加$label身份码到桌面'));
      await tester.pumpAndSettle();
      expect(calls.single.method, 'pinCampusIdentity');
      expect(calls.single.arguments, {'target': target});
      expect(find.textContaining('已请求添加$label身份码'), findsOneWidget);
      expect(find.textContaining('已添加'), findsNothing);
    });
  }

  for (final (code, message) in [
    ('activity_not_found', '未找到可打开身份码的拼多多应用'),
    ('security_error', '请检查「桌面快捷方式」权限'),
    ('pin_unsupported', '当前桌面不支持固定快捷方式'),
    ('shortcut_failed', '无法将拼多多身份码添加到桌面'),
  ]) {
    testWidgets('pin reports $code', (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_channel, (call) async {
        throw PlatformException(code: code);
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
      await _pumpCampus(tester, CampusTab.identity);
      await tester.tap(find.byKey(const ValueKey('pin-identity-pinduoduo')));
      await tester.pumpAndSettle();
      expect(find.text(message), findsOneWidget);
    });
  }

  for (final (tab, target, code, message) in [
    (CampusTab.overview, 'taobao', 'security_error', '系统限制打开淘宝'),
    (CampusTab.identity, 'pinduoduo', 'activity_not_found', '未找到可打开身份码的拼多多应用'),
  ]) {
    testWidgets('${tab.name} opens $target directly and reports $code', (
      tester,
    ) async {
      final calls = <MethodCall>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_channel, (call) async {
        calls.add(call);
        throw PlatformException(code: code);
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
      await _pumpCampus(tester, tab);
      await tester.tap(find.byKey(ValueKey('identity-$target')));
      await tester.pumpAndSettle();
      expect(calls.single.method, 'openCampusIdentity');
      expect(calls.single.arguments, {'target': target});
      expect(find.text(message), findsOneWidget);
    });
  }

  testWidgets('pin actions are Android only', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await _pumpCampus(tester, CampusTab.identity);
      expect(find.textContaining('到桌面'), findsNothing);
      expect(find.text('更多快捷入口'), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('overview keeps direct actions and shows the query time', (
    tester,
  ) async {
    await _pumpCampus(tester, CampusTab.overview);
    expect(find.text('最近查询 2026-12-14 08:30'), findsOneWidget);
    expect(find.textContaining('到桌面'), findsNothing);
    expect(find.byKey(const ValueKey('identity-pinduoduo')), findsOneWidget);
    expect(find.byKey(const ValueKey('identity-taobao')), findsOneWidget);
  });
}
