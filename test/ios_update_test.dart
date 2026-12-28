import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/app_version.dart';
import 'package:newclass/core/update/update_settings.dart';
import 'package:newclass/data/update_service.dart';
import 'package:newclass/features/update/update_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _manifest = '/repos/fususususu/-newclass-cuc/releases';
const _history = '/fususususu/-newclass-cuc/main/CHANGELOG.md';
Map<String, dynamic> _asset(String name) => {
  'name': name,
  'size': 10 << 20,
  'sha256': 'A' * 64,
};
Map<String, dynamic> _metadata({bool extended = true}) => {
  'versionName': '1.6.0',
  'versionCode': 32,
  'publishedAt': '2026-12-15T04:00:00Z',
  'notes': '支持自习',
  'assets': [
    if (extended) _asset('xiehe-extended-unsigned.ipa'),
    _asset('xiehe-unsigned.ipa'),
  ],
};

String _release({bool extended = true}) => jsonEncode([
  {
    'tag_name': 'v1.0.32',
    'published_at': '2026-12-15T04:00:00Z',
    'draft': false,
    'prerelease': false,
    'body': '支持自习',
    'assets': [
      for (final name in [
        'xiehe-unsigned.ipa',
        if (extended) 'xiehe-extended-unsigned.ipa',
      ])
        {
          'name': name,
          'state': 'uploaded',
          'size': 10 << 20,
          'digest': 'sha256:${'a' * 64}',
          'browser_download_url':
              'https://github.com/fususususu/-newclass-cuc/releases/download/v1.0.32/$name',
        },
    ],
  },
]);
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('newclass/native');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final native = <MethodCall>[];
  final requests = <Uri>[];
  late Map<String, dynamic> bundle;
  late bool extended;
  late bool canOpen;
  setUp(() {
    native.clear();
    requests.clear();
    extended = true;
    canOpen = true;
    bundle = {'name': '1.5.0', 'code': 31, 'extended': true};
    SharedPreferences.setMockInitialValues({
      'update.route': 'cdn.gh-proxy.org',
    });
    messenger.setMockMethodCallHandler(channel, (call) async {
      native.add(call);
      return switch (call.method) {
        'appVersion' => bundle,
        'openIOSRelease' => canOpen,
        _ => null,
      };
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    expect(
      native.map((e) => e.method),
      everyElement(isIn(['appVersion', 'openIOSRelease'])),
    );
    expect(native.map((e) => e.arguments), everyElement(isNull));
    expect(
      requests.map((e) => e.path),
      everyElement(isIn([_manifest, _history])),
    );
  });
  MockClient client() => MockClient((request) async {
    requests.add(request.url);
    final value = request.url.path == _history
        ? '# Changelog\n\n前言\n## 1.5.0\n- 历史说明'
        : _release(extended: extended);
    return http.Response.bytes(utf8.encode(value), 200);
  });
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);
  Future<BuildContext> mount(WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: UpdatePreferences())),
    );
    await tester.pumpAndSettle();
    expect(find.text('清理更新缓存'), findsNothing);
    return tester.element(find.byType(UpdatePreferences));
  }

  test('unsigned IPA eligibility depends on edition and build number', () {
    final info = IOSUpdateInfo.fromJson(_metadata());
    const current = InstalledVersion(31, '1.6.0');
    expect(info.availableFor(current), isTrue);
    expect(info.assetFor(current)?.name, 'xiehe-unsigned.ipa');
    expect(info.extended?.sha256, 'a' * 64);
    expect(info.availableFor(const InstalledVersion(32, '1.5.0')), isFalse);
    expect(info.availableFor(const InstalledVersion(33, '1.5.0')), isFalse);
    final standard = _asset('xiehe-unsigned.ipa');
    for (final invalid in [
      {'versionCode': '32'},
      {'publishedAt': 'bad'},
      {'notes': null},
      {
        'assets': [_asset('newclass.apk')],
      },
      {
        'assets': [_asset('xiehe-extended-unsigned.ipa')],
      },
      {
        'assets': [standard, standard],
      },
      {
        'assets': [
          {...standard, 'size': -1},
        ],
      },
      {
        'assets': [
          {...standard, 'sha256': 'bad'},
        ],
      },
    ]) {
      expect(
        () => IOSUpdateInfo.fromJson({..._metadata(), ...invalid}),
        throwsA(isA<UpdateException>()),
      );
    }
  });

  test('iOS retries transient GitHub failure only once', () async {
    final service = UpdateService(
      client: MockClient((request) async {
        requests.add(request.url);
        expect(request.followRedirects, isFalse);
        if (requests.length < 2) return http.Response('bad', 502);
        return http.Response.bytes(utf8.encode(_release()), 200);
      }),
    );
    addTearDown(service.close);
    expect((await service.fetchIOSLatest()).versionCode, 32);
    expect(requests.map((uri) => uri.host), [
      'api.github.com',
      'api.github.com',
    ]);
    expect(requests.map((uri) => uri.path), everyElement(_manifest));
  });

  testWidgets(
    'Bundle identity fails closed and Android endpoints cannot run on iOS',
    (tester) async {
      final service = UpdateService(client: client());
      addTearDown(service.close);
      expect(await AppVersion.label(), '协和 1.5.0 (31) · 增强版');
      expect((await service.currentVersion()).extended, isTrue);
      await expectLater(service.fetchLatest(), throwsA(isA<UpdateException>()));
      await expectLater(service.check(), throwsA(isA<UpdateException>()));
      bundle.remove('extended');
      await expectLater(
        service.currentVersion(),
        throwsA(isA<UpdateException>()),
      );
      expect(await AppVersion.label(), '协和');
      expect(requests, isEmpty);
    },
    variant: ios,
  );

  testWidgets(
    'manual check uses only ios.json and opens only the fixed native release page on request',
    (tester) async {
      await http.runWithClient(() async {
        final context = await mount(tester);
        final settings = await UpdateSettings.load();
        await settings.setAutomatic(false);
        if (!context.mounted) fail('Missing preferences');
        await checkAutomaticUpdate(context);
        expect(native, isEmpty);
        expect(requests, isEmpty);
        if (!context.mounted) fail('Missing preferences');
        final dialog = openUpdateCenter(context);
        await tester.pumpAndSettle();
        expect(find.text('发现新版本'), findsOneWidget);
        expect(
          find.textContaining('xiehe-extended-unsigned.ipa'),
          findsOneWidget,
        );
        expect(find.textContaining('重新签名'), findsOneWidget);
        expect(find.text('下载更新'), findsNothing);
        expect(native.map((e) => e.method), ['appVersion']);
        expect(requests.single.path, _manifest);
        expect(requests.single.host, 'api.github.com');
        canOpen = false;
        await tester.tap(find.text('打开发布页'));
        await tester.pumpAndSettle();
        expect(find.text('无法打开发布页'), findsOneWidget);
        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();
        canOpen = true;
        await tester.tap(find.text('打开发布页'));
        await tester.pumpAndSettle();
        expect(native.map((e) => e.method), [
          'appVersion',
          'openIOSRelease',
          'openIOSRelease',
        ]);
        await tester.tap(find.text('稍后'));
        await tester.pumpAndSettle();
        await dialog;
        expect(requests, hasLength(1));
      }, client);
    },
    variant: ios,
  );

  testWidgets(
    'missing extended package never offers a standard upgrade and history needs no Android metadata',
    (tester) async {
      extended = false;
      await http.runWithClient(() async {
        final context = await mount(tester);
        await checkAutomaticUpdate(context);
        if (!context.mounted) fail('Missing preferences');
        final dialog = openUpdateCenter(context);
        await tester.pumpAndSettle();
        expect(find.text('增强版暂未发布'), findsOneWidget);
        expect(find.text('打开发布页'), findsNothing);
        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();
        await dialog;
        await tester.tap(find.text('完整更新历史'));
        await tester.pumpAndSettle();
        expect(find.text('历史说明'), findsOneWidget);
        expect(find.text('前言'), findsNothing);
        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();
        expect(requests.map((uri) => uri.path), [
          _manifest,
          _manifest,
          _history,
        ]);
        expect(requests.map((uri) => uri.host), [
          'api.github.com',
          'api.github.com',
          'raw.githubusercontent.com',
        ]);
      }, client);
    },
    variant: ios,
  );

  testWidgets(
    'automatic iOS checks honor skips without writing Android cache',
    (tester) async {
      bundle['extended'] = false;
      await http.runWithClient(() async {
        final context = await mount(tester);
        final dialog = checkAutomaticUpdate(context);
        await tester.pumpAndSettle();
        expect(find.textContaining('xiehe-unsigned.ipa'), findsOneWidget);
        await tester.tap(find.text('跳过此版本'));
        await tester.pumpAndSettle();
        await dialog;
        if (!context.mounted) fail('Missing preferences');
        await checkAutomaticUpdate(context);
        await tester.pumpAndSettle();
        expect(find.text('发现新版本'), findsNothing);
        expect((await UpdateSettings.load()).skipped, 32);
        expect(
          (await SharedPreferences.getInstance()).containsKey('update.release'),
          isFalse,
        );
        expect(requests.map((uri) => uri.path), [_manifest, _manifest]);
      }, client);
    },
    variant: ios,
  );
}
