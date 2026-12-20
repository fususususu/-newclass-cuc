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
  Future<ScheduleData> fetchSchedule() async {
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
  Future<CaptchaChallenge> fetchCaptcha() async {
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
    const cookies = '{"jwgl.nustti.edu.cn":{"session":"sample"}}';
    final timetable = http.Response.bytes(
      utf8.encode('''
        <select name="xnxq01id"><option selected value="2026-2027-1"></option></select>
        <table id="kbtable"><tr><th>节次</th></tr>
        <tr><th>1,2节</th><td><div class="kbcontent">示例课程</div></td></tr></table>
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
      await store.saveSetup(
        account: 'sample',
        password: 'sample',
        roomNo: '1234',
      );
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

    testWidgets('waits for usable cookies and the morning window', (
      tester,
    ) async {
      for (final raw in [null, '', 'invalid', '{}']) {
        if (raw != null) await store.saveScheduleCookies(raw);
        expect(await service.maybeDailySilentSync(), isFalse);
        expect(store.scheduleAutoSyncAttempt, isNull);
      }
      await store.saveScheduleCookies(cookies);
      final night = morning.subtract(const Duration(hours: 9));
      expect(await service.maybeDailySilentSync(now: night), isFalse);
      expect(store.scheduleAutoSyncAttempt, isNull);
      expect(requests, isEmpty);

      expect(await service.maybeDailySilentSync(), isTrue);
      expect(requests.single.url.path, '/jsxsd/xskb/xskb_list.do');
      expect(requests.single.headers['cookie'], 'session=sample');
      expect(store.schedule?.courses.single.name, '示例课程');
      expect(await store.readScheduleCookies(), contains('refreshed'));
      expect(store.scheduleAutoSyncAttempt, morning);
    }, variant: ios);

    testWidgets(
      'expired cookies never trigger captcha login and attempts are throttled',
      (tester) async {
        await store.saveScheduleCookies(cookies);
        respond = () async => http.Response('login', 200);
        expect(await service.maybeDailySilentSync(), isFalse);
        expect(requests.single.url.path, '/jsxsd/xskb/xskb_list.do');
        expect(store.scheduleAutoSyncAttempt, morning);
        expect(
          await service.maybeDailySilentSync(
            now: morning.add(const Duration(hours: 14)),
          ),
          isFalse,
        );
        expect(requests, hasLength(1));
        respond = () async => timetable;
        expect(
          await service.maybeDailySilentSync(
            now: morning.add(const Duration(hours: 24)),
          ),
          isTrue,
        );
        expect(requests, hasLength(2));
      },
      variant: ios,
    );

    testWidgets('discards the old response after a switch', (tester) async {
      await store.saveScheduleCookies(cookies);
      respond = () async {
        await store.updateAccount('another-sample');
        return timetable;
      };
      expect(await service.maybeDailySilentSync(), isFalse);
      expect(requests, hasLength(1));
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
    await store.saveSetup(
      account: 'testuser',
      password: 'sample',
      roomNo: '0000',
    );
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
      await store.saveSetup(
        account: 'testuser',
        password: 'secret',
        roomNo: '2620',
      );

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
    await store.saveSetup(
      account: 'testuser',
      password: 'secret',
      roomNo: '2620',
    );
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
