import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/features/backup/backup.dart';
import 'package:newclass/features/backup/backup_data.dart';
import 'package:newclass/features/backup/backup_service.dart';
import 'package:newclass/features/setup/setup_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

const _bridge = MethodChannel('newclass/backup');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SettingsStore source;
  late SharedPreferences prefs;
  late String plain, locked;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'update.automatic': false});
    prefs = await SharedPreferences.getInstance();
    source = SettingsStore(prefs, FakeCredentialStore());
    await source.load();
    await source.saveSetup(
      account: 'example-user',
      password: 'test-login',
      roomNo: '1001',
    );
    final service = BackupService(source);
    Future<String> sample(bool include) async => (await service.capture({
      BackupItem.updates,
    }, includeCredentials: include)).encode();
    plain = await sample(false);
    locked = await sample(true);
    await prefs.setBool('update.automatic', true);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_bridge, null);
    source.dispose();
  });

  Future<void> tap(WidgetTester tester, String label) async {
    final target = find.text(label).last;
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> pump(
    WidgetTester tester,
    SettingsStore store,
    Future<Object?> Function(MethodCall) handler, {
    bool setup = false,
  }) async {
    tester.view.physicalSize = const Size(400, 840);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _bridge,
      handler,
    );
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: store),
          Provider.value(value: WidgetPublisher(enabled: false)),
        ],
        child: MaterialApp(
          home: setup ? const SetupScreen() : const BackupPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'personal code preview ignores friend QR, handles camera refusal and waits for confirmation',
    (tester) async {
      var code = 'NCF1:friend';
      var decoded = 0;
      await pump(tester, source, (call) async {
        if (call.method == 'scan') throw PlatformException(code: 'camera');
        if (call.method == 'image') return code;
        expect(call.method, 'decode');
        decoded++;
        return plain;
      });
      await tap(tester, '扫码恢复');
      expect(find.textContaining('相机不可用'), findsOneWidget);
      await tap(tester, '从图片恢复');
      expect(decoded, 0);
      expect(find.text('恢复预览'), findsNothing);
      code = 'NCS1:settings';
      await tap(tester, '从图片恢复');
      await tap(tester, '取消');
      expect(prefs.getBool('update.automatic'), isTrue);
      await tap(tester, '从图片恢复');
      await tap(tester, '确认恢复');
      expect(prefs.getBool('update.automatic'), isFalse);
      expect(source.originalSchedule, isNull);
    },
  );

  testWidgets(
    'select all never opts in to credentials, encryption requires an independent passphrase',
    (tester) async {
      final calls = <MethodCall>[];
      await pump(tester, source, (call) async {
        calls.add(call);
        throw PlatformException(code: 'capacity');
      });
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isFalse,
      );
      await tap(tester, '取消全选');
      await tap(tester, '全选');
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isFalse,
      );
      await tap(tester, '取消全选');
      await tap(tester, BackupItem.updates.label);
      await tap(tester, '生成设置码');
      expect(calls.single.method, 'generate');
      expect(calls.single.arguments['password'], isNull);
      expect(calls.single.arguments['document'], isNot(contains('test-login')));
      expect(
        calls.single.arguments['document'],
        isNot(contains('example-user')),
      );
      expect(find.textContaining('放不下'), findsOneWidget);
      await tap(tester, '包含教务账号和密码');
      await tap(tester, '生成加密设置码');
      for (final pass in ['test-login', 'independent-test']) {
        for (var i = 0; i < 2; i++) {
          await tester.enterText(find.byType(TextField).at(i), pass);
        }
        await tap(tester, '生成');
        if (pass == 'test-login') expect(calls, hasLength(1));
      }
      expect(calls, hasLength(2));
      expect(calls.last.arguments['password'], 'independent-test');
      expect(
        BackupData.decode(
          calls.last.arguments['document'],
          encrypted: true,
        ).account,
        'example-user',
      );
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isFalse,
      );
    },
  );

  for (final encrypted in [false, true]) {
    testWidgets('setup stages settings until submitted, encrypted=$encrypted', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({'update.automatic': true});
      final fresh = await SharedPreferences.getInstance();
      final store = SettingsStore(fresh, FakeCredentialStore());
      await store.load();
      addTearDown(store.dispose);
      await pump(tester, store, (call) async {
        if (call.method == 'scan') return encrypted ? 'NCE1:test' : 'NCS1:test';
        expect(call.method, 'decode');
        expect(
          call.arguments['password'],
          encrypted ? 'independent-test' : null,
        );
        return encrypted ? locked : plain;
      }, setup: true);
      Future<void> import() async {
        await tap(tester, '从设置码恢复');
        await tap(tester, '扫码恢复');
        if (encrypted) {
          await tester.enterText(
            find.byType(TextField).last,
            'independent-test',
          );
          await tap(tester, '解密');
        }
        expect(find.text('恢复预览'), findsOneWidget);
        expect(find.text('test-login'), findsNothing);
        await tap(tester, '填入设置');
      }

      await import();
      final fields = find.byType(TextField);
      String text(int i) =>
          tester.widget<TextField>(fields.at(i)).controller!.text;
      expect(text(0), encrypted ? 'example-user' : '');
      expect(text(1), encrypted ? 'test-login' : '');
      expect(text(2), isEmpty);
      expect(store.isConfigured, isFalse);
      expect(fresh.getBool('update.automatic'), isTrue);
      if (encrypted) {
        await tester.tap(find.byTooltip('取消导入'));
        await tester.pumpAndSettle();
        expect(text(0), isEmpty);
        expect(text(1), isEmpty);
        await import();
      } else {
        await tester.enterText(fields.at(0), 'another-user');
        await tester.enterText(fields.at(1), 'new-password');
      }
      await tester.enterText(fields.at(2), '2002');
      await tester.pump();
      await tap(tester, '开始使用');
      expect(store.isConfigured, isTrue);
      expect(fresh.getBool('update.automatic'), isFalse);
      expect(store.originalSchedule, isNull);
      expect(fresh.containsKey(SettingsStore.scheduleKey), isFalse);
    });
  }
}
