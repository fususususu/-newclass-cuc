import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/background/background_diagnostics.dart';
import 'package:newclass/features/settings/diagnostic_report.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('newclass/native');
  final now = DateTime(2026, 9, 10, 12, 30, 41);
  const secret = 'SENSITIVE';
  setUp(
    () => SharedPreferences.setMockInitialValues({
      'diagnostics.schedule.v1': jsonEncode({
        'scope': '0',
        'checked': now.millisecondsSinceEpoch,
        'outcome': 'network',
        'attemptOutcome': 'success $secret',
        'raw': secret,
      }),
      'settings.password': secret,
      'cookies': secret,
      'cache.power_history': secret,
    }),
  );
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });

  test('只输出固定状态码和分钟级时间，恶意字段及无效时间一律丢弃', () {
    final report = diagnosticReport(
      checked: now,
      local: RefreshDiagnostics(
        schedule: RefreshRecord(checked: now, outcome: RefreshOutcome.expired),
        power: const RefreshRecord(
          attemptOutcome: RefreshOutcome.ambiguousRoom,
        ),
        syncedAt: DateTime(1970),
      ),
      system: {
        for (final key in [
          'brand',
          'manufacturer',
          'roomNo',
          'course',
          'error',
          'password',
          'account',
          'cookies',
          'widgets',
          'lastResult',
          'powerSaver',
          'restricted',
          'backgroundRefresh',
        ])
          key: 'success\n$secret',
        'workState': 'ENQUEUED',
        'nextAt': 99999999999999999,
        'exempt': false,
      },
    );
    expect(report, contains('ENQUEUED'));
    expect(report, contains('预计执行 unknown'));
    expect(report, contains('电池优化豁免 off'));
    expect(report, contains('2026-09-10 12:30 expired'));
    expect(report, contains('ambiguousRoom'));
    expect(report, isNot(contains('1970')));
    expect(report, isNot(contains(secret)));
    expect(report, isNot(contains('12:30:41')));
  });

  testWidgets('仅主动复制或导出预览文本，取消保存不会发送或重试', (tester) async {
    final calls = <MethodCall>[];
    final clipboard = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'backgroundDiagnostics') {
        return {
          'lastResult': 'failed',
          'workState': 'RUNNING $secret',
          'roomNo': secret,
          'error': secret,
        };
      }
      return false;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard.add(call.arguments['text']);
      }
      return null;
    });
    await tester.pumpWidget(const MaterialApp(home: DiagnosticReportPage()));
    await tester.pumpAndSettle();
    expect(calls.map((e) => e.method), ['backgroundDiagnostics']);
    expect(clipboard, isEmpty);
    final text = tester
        .widget<Text>(find.textContaining('newclass 诊断报告'))
        .data!;
    expect(text, contains('network'));
    expect(text, contains('系统调度 unknown'));
    expect(text, contains('后台任务 failed'));
    expect(text, isNot(contains(secret)));
    await tester.ensureVisible(find.text('复制报告'));
    await tester.tap(find.text('复制报告'));
    await tester.pumpAndSettle();
    expect(clipboard, [text]);
    expect(calls, hasLength(1));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('导出 TXT'));
    await tester.tap(find.text('导出 TXT'));
    await tester.pumpAndSettle();
    expect(calls.map((e) => e.method), ['backgroundDiagnostics', 'saveExport']);
    expect(calls.last.arguments['name'], 'newclass-diagnostics.txt');
    expect(utf8.decode(calls.last.arguments['bytes']), text);
    expect(find.text('已取消导出'), findsOneWidget);
  });

  testWidgets('读取和导出异常不泄露原文，仍可预览本机记录', (tester) async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw PlatformException(code: secret, message: secret),
    );
    await tester.pumpWidget(const MaterialApp(home: DiagnosticReportPage()));
    await tester.pumpAndSettle();
    expect(find.textContaining('network'), findsOneWidget);
    await tester.ensureVisible(find.text('导出 TXT'));
    await tester.tap(find.text('导出 TXT'));
    await tester.pumpAndSettle();
    expect(find.text('导出失败，请重试'), findsOneWidget);
    expect(find.textContaining(secret), findsNothing);
  });
}
