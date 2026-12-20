import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/data/pickup_history.dart';
import 'package:newclass/features/campus/campus_screen.dart';
import 'package:provider/provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/features/pickup/pickup_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  for (final switched in [true, false]) {
    testWidgets(
      switched
          ? 'iOS drops a manual response after switching accounts'
          : 'iOS manual query stays in memory without a readable account',
      (tester) async {
        FlutterSecureStorage.setMockInitialValues({
          if (switched) 'academic_account': 'fixture-a',
        });
        var requests = 0;
        final client = MockClient((request) async {
          requests++;
          if (switched) {
            FlutterSecureStorage.setMockInitialValues({
              'academic_account': 'fixture-b',
            });
          }
          return http.Response(
            '{"code":200,"data":{"saved":0,"code_pick":"309618"}}',
            200,
          );
        });
        await http.runWithClient(() async {
          await tester.pumpWidget(
            const MaterialApp(home: Scaffold(body: PickupScreen())),
          );
          await tester.pumpAndSettle();
          await tester.enterText(find.byType(TextField), '20261214000008');
          await tester.tap(find.text('查询'));
          await tester.pumpAndSettle();
          expect(requests, 1);
          expect(find.text('309618'), switched ? findsNothing : findsOneWidget);
          if (switched) expect(find.text('20261214000008'), findsNothing);
          expect(await PickupHistoryStore().load(), isEmpty);
          expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
        }, () => client);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }

  testWidgets(
    'iOS retained campus page resets input when the account changes',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'academic_account': 'fixture-a',
      });
      final store = SettingsStore(
        await SharedPreferences.getInstance(),
        SecureCredentialStore(),
      );
      await store.load();
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: store,
          child: MaterialApp(
            home: Scaffold(
              body: CampusScreen(
                tab: CampusTab.pickup,
                onSelected: (_) {},
                active: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '20261214000008');
      await store.saveSetup(
        account: 'fixture-b',
        password: 'demo',
        roomNo: '1234',
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets('shows saved pickup history for quick lookup', (tester) async {
    SharedPreferences.setMockInitialValues({
      'pickup_order_sn': '1234567890123456789',
      'pickup_history': jsonEncode([
        {
          'orderSn': '1234567890123456789',
          'cabinetName': '二号学生公寓',
          'box': '18',
          'pickupCode': '246810',
          'saved': 0,
          'otherCabinet': '',
          'queriedAt': '2026-11-26T12:30:00.000',
        },
      ]),
    });

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: PickupScreen())),
    );
    await tester.pumpAndSettle();

    expect(find.text('外卖柜查询'), findsOneWidget);
    expect(find.text('历史订单'), findsOneWidget);
    expect(find.text('二号学生公寓'), findsOneWidget);
    expect(find.text('在柜中'), findsOneWidget);
    expect(find.textContaining('尾号 456789'), findsOneWidget);
    expect(find.text('清空'), findsOneWidget);
    String? copied;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    await tester.tap(find.byTooltip('复制订单号'));
    await tester.pumpAndSettle();
    expect(copied, '1234567890123456789');
    await tester.longPress(find.text('二号学生公寓'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(find.text('历史订单'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('pickup_order_sn'), isNull);
    expect(prefs.getString('pickup_history'), '[]');
  });

  testWidgets(
    'explicit paste previews only candidates, cancels, then retries only a failed order',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(420, 1500));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const collected = '20261214000001';
      const failed = '20261214000002';
      const available = '20261214000003';
      const excluded = '20261214000004';
      final requests = <String>[];
      var reads = 0;
      String? copied;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') {
          reads++;
          return {
            'text':
                '取件码 246810 电话 13800138000 订单号 $collected\n$failed $available $available $excluded',
          };
        }
        if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
        return null;
      });
      final client = MockClient((request) async {
        expect(request.url.path, '/api/v3/ele/save/info');
        final order = jsonDecode(request.body)['sn'] as String;
        requests.add(order);
        if (order == failed && requests.length == 2) {
          return http.Response('', 503);
        }
        return http.Response(
          jsonEncode({
            'code': 200,
            'data': {
              'saved': order == collected ? 1 : 0,
              'code_pick': order == failed ? '456123' : '309618',
            },
          }),
          200,
        );
      });
      await http.runWithClient(() async {
        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: PickupScreen())),
        );
        await tester.pumpAndSettle();
        expect(reads, 0);
        await tester.tap(find.text('粘贴识别'));
        await tester.pumpAndSettle();
        expect(find.byType(CheckboxListTile), findsNWidgets(4));
        expect(find.textContaining('13800138000'), findsNothing);
        expect(find.textContaining('246810'), findsNothing);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(requests, isEmpty);
        await tester.tap(find.text('粘贴识别'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(excluded));
        await tester.pumpAndSettle();
        expect(requests, isEmpty);
        await tester.tap(find.text('确认查询'));
        await tester.pumpAndSettle();
        expect(requests, [collected, failed, available]);
        expect(
          tester.getTopLeft(find.text('309618')).dy,
          lessThan(tester.getTopLeft(find.text('外卖已取走')).dy),
        );
        expect(find.text('已取订单'), findsOneWidget);
        await tester.tap(find.byTooltip('复制取件码'));
        await tester.pumpAndSettle();
        expect(copied, '309618');
        await tester.tap(find.text('重试'));
        await tester.pumpAndSettle();
        expect(requests, [collected, failed, available, failed]);
        expect(find.text('309618'), findsOneWidget);
        expect(find.text('456123'), findsOneWidget);
        expect(find.text('重试'), findsNothing);
      }, () => client);
    },
  );
}
