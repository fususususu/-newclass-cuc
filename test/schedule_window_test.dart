import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:newclass/core/schedule/sync_window.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/data/cookie_session.dart';
import 'package:newclass/data/schedule_api.dart';
import 'package:newclass/data/schedule_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

void main() {
  final start = DateTime.utc(2026, 12, 14, 13);
  final night = DateTime.utc(2026, 12, 14, 16, 4);
  final morning = DateTime.utc(2026, 12, 14, 22);
  const instant = Duration(microseconds: 1);

  test(
    'Beijing time window is [21:00, 06:00) across midnight and time zones',
    () {
      expect(ScheduleWindow.paused(start.subtract(instant)), isFalse);
      expect(ScheduleWindow.paused(start), isTrue);
      expect(ScheduleWindow.paused(night.toLocal()), isTrue);
      expect(ScheduleWindow.paused(morning.subtract(instant)), isTrue);
      expect(ScheduleWindow.paused(morning), isFalse);
      expect(
        ScheduleWindow.untilMorning(night),
        const Duration(hours: 5, minutes: 56),
      );
      expect(ScheduleWindow.untilMorning(morning), const Duration(days: 1));
      expect(
        SettingsStore.scheduleAutoSyncDue(
          now: morning,
          fetchedAt: null,
          lastAttempt: night,
        ),
        isTrue,
      );
      expect(
        SettingsStore.scheduleAutoSyncDue(
          now: morning,
          fetchedAt: night,
          lastAttempt: night,
        ),
        isFalse,
      );
    },
  );

  test('manual and silent sync at 00:04 do not start a session or consume the daily attempt', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore(
      await SharedPreferences.getInstance(),
      FakeCredentialStore(),
    );
    await store.load();
    await store.saveSetup(account: 'demo', password: 'sample', roomNo: '0000');
    var created = 0;
    final service = ScheduleService(
      store: store,
      widgets: WidgetPublisher(enabled: false),
      clock: () => night,
      apiFactory: () {
        created++;
        return ScheduleApi();
      },
    );
    await expectLater(service.begin(), throwsA(isA<SchedulePausedException>()));
    expect(await service.maybeDailySilentSync(), isFalse);
    expect(store.scheduleAutoSyncAttempt, isNull);
    expect(created, 0);
  });

  test('an in-flight session stops before a redirect or captcha and releases the morning retry', () async {
    var now = start.subtract(instant);
    var calls = 0;
    final session = CookieSession(
      client: MockClient((request) async {
        calls++;
        now = start;
        return http.Response('', 302, headers: {'location': '/login'});
      }),
    );
    final api = ScheduleApi(session: session, clock: () => now);
    SharedPreferences.setMockInitialValues({});
    final credentials = FakeCredentialStore();
    final store = SettingsStore(
      await SharedPreferences.getInstance(),
      credentials,
    );
    await store.load();
    await store.saveSetup(account: 'demo', password: 'sample', roomNo: '0000');
    credentials.cookies = '{"test":{"demo":"fixture"}}';
    final service = ScheduleService(
      store: store,
      widgets: WidgetPublisher(enabled: false),
      clock: () => now,
      apiFactory: () => api,
    );
    expect(await service.maybeDailySilentSync(), isFalse);
    expect(store.scheduleAutoSyncAttempt, isNull);
    expect(calls, 1);
    await expectLater(
      api.fetchCaptcha(),
      throwsA(isA<SchedulePausedException>()),
    );
    await expectLater(
      api.fetchSchedule(),
      throwsA(isA<SchedulePausedException>()),
    );
    expect(calls, 1);
  });
}
