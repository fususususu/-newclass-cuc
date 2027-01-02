import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/data/cookie_session.dart';
import 'package:newclass/data/schedule_api.dart';
import 'package:newclass/data/schedule_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

ScheduleData _schedule(DateTime fetchedAt) => ScheduleData(
  semester: '2026-2027-1',
  timeModeId: 'MODE',
  weekdays: ScheduleData.weekdayNames,
  slots: const [
    ScheduleSlot(label: '1,2节', sections: [1, 2], timeRange: '08:00-09:40'),
  ],
  courses: const [],
  notes: const [],
  fetchedAt: fetchedAt,
);

class _FakeScheduleApi extends ScheduleApi {
  _FakeScheduleApi(this.data);

  final ScheduleData data;
  int fetchCount = 0;

  @override
  bool get hasCookies => true;

  @override
  void importCookiesJson(String raw) {}

  @override
  String exportCookiesJson() => '{"fake":true}';

  @override
  Future<ScheduleData> fetchSchedule({bool silent = false}) async {
    fetchCount++;
    return data;
  }

  @override
  void close() {}
}

class _LoginApi extends _FakeScheduleApi {
  _LoginApi(super.data);

  int challenges = 0;
  final submissions = <(String, String)>[];

  @override
  bool get hasCookies => false;

  @override
  Future<CaptchaChallenge> fetchCaptcha({bool retryDead = false}) async {
    challenges++;
    return CaptchaChallenge(
      uid: 'sample-$challenges',
      imageBytes: Uint8List.fromList([challenges]),
    );
  }

  @override
  Future<void> login({
    required String username,
    required String password,
    required String captchaUid,
    required String answer,
  }) async {
    submissions.add((captchaUid, answer));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('iOS foreground daily sync', () {
    final ios = TargetPlatformVariant.only(TargetPlatform.iOS);
    final morning = DateTime.utc(2026, 12, 1, 22); // 06:00 Beijing time
    final cookies = jsonEncode({
      for (final url in ScheduleApi.bases)
        Uri.parse(url).host: {'session': 'sample'},
    });
    final timetable = http.Response.bytes(
      utf8.encode('''
        <div>2026-2027学年第1学期学生个人课程表</div>
        <table id="Table1"><tr><td>示例课程<br>周一第1-2节{第1-16周}<br>教师<br>A101</td></tr></table>
      '''),
      200,
      headers: {'set-cookie': 'session=refreshed'},
    );
    late SettingsStore store;
    late ScheduleService service;
    late Future<http.Response> Function() respond;
    late List<http.Request> requests;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      requests = [];
      respond = () async => timetable;
      store = SettingsStore(
        await SharedPreferences.getInstance(),
        FakeCredentialStore(),
      );
      await store.load();
      await store.saveSetup(account: 'sample', password: 'sample');
      service = ScheduleService(
        store: store,
        widgets: WidgetPublisher(enabled: false),
        clock: () => morning,
        apiFactory: () => ScheduleApi(
          clock: () => morning,
          session: CookieSession(
            client: MockClient((request) async {
              requests.add(request);
              return respond();
            }),
          ),
        ),
      );
    });

    testWidgets('requires usable cookies and permits night sync', (
      tester,
    ) async {
      for (final raw in [null, '', 'invalid', '{}']) {
        if (raw != null) await store.saveScheduleCookies(raw);
        expect(
          await tester.runAsync(() => service.maybeDailySilentSync()),
          isFalse,
        );
        expect(store.scheduleAutoSyncAttempt, isNull);
      }
      await store.saveScheduleCookies(cookies);
      final night = morning.subtract(const Duration(hours: 9));
      expect(requests, isEmpty);
      // Timetable parsing runs in a real isolate outside the widget fake clock.
      expect(
        await tester.runAsync(() => service.maybeDailySilentSync(now: night)),
        isTrue,
      );
      expect(requests.map((r) => r.url.path), everyElement('/xskbcx.aspx'));
      expect(
        requests.map((r) => r.url.host),
        unorderedEquals(ScheduleApi.bases.map((b) => Uri.parse(b).host)),
      );
      expect(
        requests.map((r) => r.headers['cookie']),
        everyElement('session=sample'),
      );
      expect(store.schedule?.courses.single.name, '示例课程');
      expect(await store.readScheduleCookies(), contains('refreshed'));
      expect(store.scheduleAutoSyncAttempt, night);
    }, variant: ios);

    testWidgets(
      'expired cookies never trigger captcha login and attempts are throttled',
      (tester) async {
        await store.saveScheduleCookies(cookies);
        respond = () async => http.Response('login', 401);
        expect(
          await tester.runAsync(() => service.maybeDailySilentSync()),
          isFalse,
        );
        expect(requests.map((r) => r.url.path), everyElement('/xskbcx.aspx'));
        expect(
          requests.map((r) => r.url.host),
          unorderedEquals(ScheduleApi.bases.map((b) => Uri.parse(b).host)),
        );
        expect(store.scheduleAutoSyncAttempt, morning);
        expect(
          await tester.runAsync(
            () => service.maybeDailySilentSync(
              now: morning.add(const Duration(hours: 14)),
            ),
          ),
          isFalse,
        );
        expect(requests, hasLength(ScheduleApi.bases.length));
        respond = () async => timetable;
        expect(
          await tester.runAsync(
            () => service.maybeDailySilentSync(
              now: morning.add(const Duration(hours: 24)),
            ),
          ),
          isTrue,
        );
        expect(requests, hasLength(2 * ScheduleApi.bases.length));
      },
      variant: ios,
    );

    testWidgets('discards the old response after a switch', (tester) async {
      await store.saveScheduleCookies(cookies);
      respond = () async {
        if (requests.length == 1) await store.updateAccount('another-sample');
        return timetable;
      };
      expect(
        await tester.runAsync(() => service.maybeDailySilentSync()),
        isFalse,
      );
      expect(requests, hasLength(ScheduleApi.bases.length));
      expect(store.account, 'another-sample');
      expect(store.schedule, isNull);
      expect(await store.readScheduleCookies(), isNull);
      expect(store.scheduleAutoSyncAttempt, isNull);
    }, variant: ios);
  });

  test('silent sync skips an OCR result with a missing operator', () async {
    const channel = MethodChannel('newclass/native');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'ocrCaptcha');
      final image = call.arguments['bytes'] as Uint8List;
      return [image.single == 1 ? '94=' : '3+5='];
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = SettingsStore(prefs, FakeCredentialStore());
    await store.load();
    await store.saveSetup(account: 'testuser', password: 'sample');
    final now = DateTime.utc(2026, 12, 12, 4);
    final api = _LoginApi(_schedule(now));
    final service = ScheduleService(
      store: store,
      widgets: WidgetPublisher(enabled: false),
      apiFactory: () => api,
    );

    expect(await service.maybeDailySilentSync(now: now), isTrue);
    expect(api.challenges, 2);
    expect(api.submissions, [('sample-2', '8')]);
    expect(store.schedule?.fetchedAt, now);
  });

  test(
    'daily silent sync refreshes once and then throttles for 24 hours',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = SettingsStore(prefs, FakeCredentialStore());
      await store.load();
      await store.saveSetup(account: 'testuser', password: 'secret');

      final now = DateTime.utc(2026, 11, 27, 4);
      final api = _FakeScheduleApi(_schedule(now));
      final service = ScheduleService(
        store: store,
        widgets: WidgetPublisher(enabled: false),
        apiFactory: () => api,
      );

      expect(await service.maybeDailySilentSync(now: now), isTrue);
      expect(api.fetchCount, 1);
      expect(store.schedule?.fetchedAt, now);
      expect(store.scheduleAutoSyncAttempt, now);

      expect(await service.maybeDailySilentSync(now: now), isFalse);
      expect(api.fetchCount, 1);
    },
  );

  test('daily silent sync leaves a fresh cached timetable untouched', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = SettingsStore(prefs, FakeCredentialStore());
    await store.load();
    await store.saveSetup(account: 'testuser', password: 'secret');
    final now = DateTime.utc(2026, 11, 27, 4);
    await store.saveSchedule(_schedule(now.subtract(const Duration(hours: 2))));

    final api = _FakeScheduleApi(_schedule(now));
    final service = ScheduleService(
      store: store,
      widgets: WidgetPublisher(enabled: false),
      apiFactory: () => api,
    );

    expect(await service.maybeDailySilentSync(now: now), isFalse);
    expect(api.fetchCount, 0);
  });
}
