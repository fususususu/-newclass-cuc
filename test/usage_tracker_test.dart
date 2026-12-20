import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/usage_tracker.dart';
import 'package:newclass/features/settings/usage_preferences.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  late DateTime now;
  late int elapsed;
  late int response;
  late List<Map<String, dynamic>> sent;
  late UsageTracker tracker;
  void pass(int seconds) {
    elapsed += seconds * 1000;
    now = now.add(Duration(seconds: seconds));
  }

  UsageTracker create({bool available = true}) => UsageTracker(
    prefs,
    available: available,
    clock: () => now,
    elapsedMs: () => elapsed,
    clientFactory: () => MockClient((request) async {
      expect(request.url.toString(), 'https://newclass.afsmc.cn/api/usage');
      expect(request.method, 'POST');
      expect(request.followRedirects, isFalse);
      final data = jsonDecode(request.body) as Map<String, dynamic>;
      expect(data.keys, unorderedEquals(['id', 'day', 'seconds']));
      expect(data['id'], matches(RegExp('^[0-9a-f]{32}\$')));
      sent.add(data);
      return http.Response('', response);
    }),
  );
  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'account': 'sample',
      'roomNo': 'demo',
    });
    prefs = await SharedPreferences.getInstance();
    now = DateTime.utc(2026, 12, 19, 2);
    elapsed = 0;
    response = 204;
    sent = [];
    tracker = create();
  });
  tearDown(() => tracker.dispose());

  test('off by default and never collects before opt in', () async {
    tracker.foreground(true);
    pass(31);
    tracker.foreground(false);
    await tracker.flush();
    expect(sent, isEmpty);
    expect(prefs.getKeys(), unorderedEquals(['account', 'roomNo']));
    await tracker.setEnabled(true);
    tracker.dispose();
    tracker = create(available: false);
    expect(tracker.enabled, isFalse);
    tracker.foreground(true);
    pass(3);
    tracker.foreground(false);
    await tracker.flush();
    expect(sent, isEmpty);
  });
  test('multiple visits and restarts keep one daily ID, exclude background and repeat events', () async {
    await tracker.setEnabled(true);
    tracker.foreground(true);
    pass(7);
    tracker.foreground(true);
    pass(4);
    tracker.foreground(false);
    tracker.foreground(false);
    await tracker.flush();
    expect(sent.single['seconds'], 11);
    pass(3600);
    tracker.dispose();
    tracker = create();
    tracker.foreground(true);
    pass(23);
    tracker.foreground(false);
    await tracker.flush();
    await tracker.flush();
    expect(sent.length, 2);
    expect(sent.last['seconds'], 34);
    expect(sent.first['id'], sent.last['id']);
  });
  test(
    'splits on Beijing midnight, rotates ID, clock adjustment adds no time',
    () async {
      now = DateTime.utc(2026, 12, 19, 15, 59, 52);
      await tracker.setEnabled(true);
      tracker.foreground(true);
      pass(20);
      tracker.foreground(false);
      await tracker.flush();
      expect(sent.map((s) => s['day']), ['2026-12-19', '2026-12-20']);
      expect(sent.map((s) => s['seconds']), [8, 12]);
      expect(sent.first['id'], isNot(sent.last['id']));
      tracker.foreground(true);
      now = now.add(const Duration(hours: 4));
      pass(2);
      tracker.foreground(false);
      await tracker.flush();
      expect(sent.last['seconds'], 14);
    },
  );
  test(
    'offline retries use cumulative data and opt out purges the queue',
    () async {
      response = 503;
      await tracker.setEnabled(true);
      tracker.foreground(true);
      pass(12);
      tracker.foreground(false);
      await tracker.flush();
      tracker.dispose();
      tracker = create();
      response = 204;
      await tracker.flush();
      expect(sent.length, 2);
      expect(sent.first, sent.last);
      tracker.foreground(true);
      pass(42);
      await tracker.setEnabled(false);
      tracker.foreground(false);
      await tracker.flush();
      expect(sent.length, 2);
      expect(prefs.get('usage.days.v1'), isNull);
      expect(prefs.get('account'), 'sample');
    },
  );
  test('a build without reporting drops queued data and old consent', () async {
    response = 503;
    await tracker.setEnabled(true);
    tracker.foreground(true);
    pass(12);
    tracker.foreground(false);
    await tracker.flush();
    expect(prefs.get('usage.days.v1'), isNotNull);
    tracker.dispose();
    tracker = create(available: false);
    await Future<void>.delayed(Duration.zero);
    expect(prefs.getKeys(), unorderedEquals(['account', 'roomNo']));
    tracker.dispose();
    tracker = create();
    expect(tracker.enabled, isFalse);
  });

  test('leaving during an upload sends the final cumulative time', () async {
    final started = Completer<void>();
    final finish = Completer<void>();
    tracker.dispose();
    tracker = UsageTracker(
      prefs,
      available: true,
      clock: () => now,
      elapsedMs: () => elapsed,
      clientFactory: () => MockClient((request) async {
        sent.add(jsonDecode(request.body) as Map<String, dynamic>);
        if (sent.length == 1) {
          started.complete();
          await finish.future;
        }
        return http.Response('', 204);
      }),
    );
    await tracker.setEnabled(true);
    tracker.foreground(true);
    final upload = tracker.flush();
    await started.future;
    pass(7);
    tracker.foreground(false);
    finish.complete();
    await upload;
    expect(sent.map((s) => s['seconds']), [0, 7]);
    expect(sent.first['id'], sent.last['id']);
  });

  test('only a 204 response acknowledges a report', () async {
    response = 200;
    await tracker.setEnabled(true);
    tracker.foreground(true);
    pass(15);
    tracker.foreground(false);
    await tracker.flush();
    response = 204;
    await tracker.flush();
    await tracker.flush();
    expect(sent.map((s) => s['seconds']), [15, 15]);
  });

  test(
    'first opt-in in the foreground registers immediately and only once',
    () async {
      tracker.foreground(true);
      expect(sent, isEmpty);
      await tracker.setEnabled(true);
      await Future<void>.delayed(Duration.zero);
      expect(sent.single['seconds'], 0);
      expect(tracker.todayConfirmed, isTrue);
      tracker.foreground(false);
      await tracker.flush();
      tracker.foreground(true);
      await tracker.flush();
      expect(sent, hasLength(1));
      await tracker.setEnabled(false);
      expect(tracker.todayConfirmed, isNull);
    },
  );

  test(
    'failed first visit is confirmed only after a successful retry',
    () async {
      tracker.foreground(true);
      response = 503;
      await tracker.setEnabled(true);
      await tracker.flush();
      expect(tracker.todayConfirmed, isFalse);
      response = 204;
      pass(7);
      tracker.foreground(false);
      await tracker.flush();
      expect(tracker.todayConfirmed, isTrue);
      expect(sent.map((s) => s['seconds']), [0, 7]);
      expect(sent.first['id'], sent.last['id']);
    },
  );

  test('old failed uploads expire after two previous days', () async {
    response = 500;
    await tracker.setEnabled(true);
    tracker.foreground(true);
    pass(31);
    tracker.foreground(false);
    await tracker.flush();
    pass(3 * 86400);
    tracker.dispose();
    tracker = create();
    await tracker.flush();
    expect(sent.length, 1);
  });
  testWidgets('turning on requires explicit consent, can be revoked', (
    tester,
  ) async {
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: tracker,
        child: const MaterialApp(home: Scaffold(body: UsagePreferences())),
      ),
    );
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(tracker.enabled, isFalse);
    await tester.tap(find.text('不参与'));
    await tester.pumpAndSettle();
    expect(tracker.enabled, isFalse);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(find.text('同意参与'));
    await tester.pumpAndSettle();
    expect(tracker.enabled, isTrue);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(tracker.enabled, isFalse);
  });
}
