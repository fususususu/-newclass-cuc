import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/data/captcha_ocr.dart';
import 'package:newclass/data/schedule_api.dart';
import 'package:newclass/data/schedule_service.dart';
import 'package:newclass/features/campus/campus_screen.dart';
import 'package:newclass/features/schedule/captcha_sheet.dart';
import 'package:newclass/features/setup/setup_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _native = MethodChannel('newclass/native');
const _storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() {
    messenger.setMockMethodCallHandler(_native, null);
    messenger.setMockMethodCallHandler(_storage, null);
  });

  testWidgets(
    'first setup keeps credentials and session in device-only Keychain',
    (tester) async {
      final saved = <String, String>{};
      final options = <Map>[];
      messenger.setMockMethodCallHandler(_storage, (call) async {
        final args = call.arguments as Map;
        options.add(args['options'] as Map);
        final key = args['key'] as String;
        switch (call.method) {
          case 'read':
            return saved[key];
          case 'write':
            saved[key] = args['value'] as String;
          case 'delete':
            saved.remove(key);
          default:
            fail('Unexpected secure storage method ${call.method}');
        }
        return null;
      });
      final prefs = await SharedPreferences.getInstance();
      final store = SettingsStore(prefs, SecureCredentialStore());
      await store.load();
      expect(store.isConfigured, isFalse);
      final widgets = WidgetPublisher(enabled: false);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: store),
            Provider.value(value: widgets),
          ],
          child: const MaterialApp(home: SetupScreen()),
        ),
      );
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), ' sample-user ');
      await tester.enterText(fields.at(1), 'sample-pass');
      await tester.enterText(fields.at(2), '1234');
      await tester.pump();
      await tester.ensureVisible(find.text('开始使用'));
      await tester.tap(find.text('开始使用'));
      await tester.pumpAndSettle();
      expect(store.isConfigured, isTrue);
      await store.saveScheduleCookies('sample-session');
      final restored = SettingsStore(prefs, SecureCredentialStore());
      await restored.load();
      expect(restored.account, 'sample-user');
      expect(restored.password, 'sample-pass');
      expect(await restored.readScheduleCookies(), 'sample-session');
      expect(restored.isConfigured, isTrue);
      for (final key in prefs.getKeys()) {
        expect('${prefs.get(key)}', isNot(contains('sample-')));
      }
      expect(options, isNotEmpty);
      for (final config in options) {
        expect(config['accessibility'], 'unlocked_this_device');
        expect(config['synchronizable'], 'false');
      }
      await restored.updatePassword('sample-change');
      expect(await restored.readScheduleCookies(), isNull);
      var created = false;
      final service = ScheduleService(
        store: restored,
        widgets: widgets,
        apiFactory: () {
          created = true;
          throw StateError('Unexpected network activity');
        },
      );
      expect(
        await service.maybeDailySilentSync(now: DateTime.utc(2026, 12, 1, 4)),
        isFalse,
      );
      expect(created, isFalse);
      expect(restored.scheduleAutoSyncAttempt, isNull);
    },
    variant: _ios,
  );

  testWidgets(
    'manual entry survives preview failure, accepts a signed answer and respects cancel',
    (tester) async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(_native, (call) async {
        calls.add(call);
        throw PlatformException(code: 'unavailable');
      });
      final image = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      );
      final challenge = CaptchaChallenge(uid: 'sample', imageBytes: image);
      expect(CaptchaOcr.isSupported, isFalse);
      expect(await CaptchaOcr.solve(image), isNull);
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox())),
      );
      final context = tester.element(find.byType(Scaffold));
      final response = showCaptchaSheet(
        context,
        challenge,
        notice: '验证码错误，请重试',
      );
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      expect(find.text('验证码错误，请重试'), findsOneWidget);
      await tester.tap(find.text('同步'));
      await tester.pumpAndSettle();
      expect(find.text('请输入计算结果'), findsOneWidget);
      await tester.tap(find.text('放大验证码'));
      await tester.pumpAndSettle();
      expect(calls.single.method, 'showCaptchaPreview');
      expect(calls.single.arguments, {'bytes': image});
      expect(find.text('缩小验证码'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '3');
      await tester.tap(find.text('切换正负号'));
      await tester.tap(find.text('同步'));
      await tester.pumpAndSettle();
      expect(await response, -3);
      final cancelled = showCaptchaSheet(context, challenge);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      expect(await cancelled, isNull);
    },
    variant: _ios,
  );

  for (final (target, label) in [('taobao', '淘宝'), ('pinduoduo', '拼多多')]) {
    testWidgets(
      'opens $target with an explicit fallback and no Android shortcuts',
      (tester) async {
        final calls = <MethodCall>[];
        messenger.setMockMethodCallHandler(_native, (call) async {
          calls.add(call);
          if (target == 'taobao') {
            throw PlatformException(code: 'activity_not_found');
          }
          return false;
        });
        await tester.pumpWidget(const MaterialApp(home: IdentityPage()));
        expect(find.textContaining('Android'), findsNothing);
        expect(find.textContaining('磁贴'), findsNothing);
        expect(find.textContaining('到桌面'), findsNothing);
        await tester.tap(find.byKey(ValueKey('identity-$target')));
        await tester.pumpAndSettle();
        expect(calls.single.method, 'openCampusIdentity');
        expect(calls.single.arguments, {'target': target});
        expect(find.textContaining('无法打开$label'), findsOneWidget);
      },
      variant: _ios,
    );
  }
}
