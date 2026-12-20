import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/background/background_diagnostics.dart';
import 'package:newclass/core/background/background_tasks_io.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/electricity_balance.dart';
import 'package:newclass/core/models/room_ref.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/data/cookie_session.dart';
import 'package:newclass/data/electricity_api.dart';
import 'package:newclass/data/electricity_service.dart';
import 'package:newclass/data/schedule_api.dart';
import 'package:newclass/data/schedule_service.dart';
import 'package:newclass/features/schedule/schedule_sync_review.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

final _day = DateTime.utc(2026, 10, 10, 4);
const _room = RoomRef(
  roomNo: '1234',
  sysid: 's',
  areaid: 'a',
  districtid: 'd',
  buildid: 'b',
  floorid: 'f',
  roomid: 'r',
  roomName: 'room',
  buildName: 'block',
  floorName: 'floor',
);
ScheduleData _data(int count, {int offset = 0, int weeks = 4}) => ScheduleData(
  semester: '2026-2027-1',
  timeModeId: '',
  weekdays: ScheduleData.weekdayNames,
  slots: ScheduleSlot.fallback,
  courses: [
    for (var i = 0; i < count; i++)
      Course(
        name: '课程$i',
        day: i + 1,
        sections: const [1, 2],
        weeks: List.generate(weeks, (j) => j + 1),
      ),
  ],
  notes: const [],
  fetchedAt: _day.add(Duration(days: offset)),
);

class _Portal extends ScheduleApi {
  _Portal(this.respond);
  final Future<ScheduleData> Function() respond;
  int count = 0;
  int challenges = 0;
  int submissions = 0;
  LoginException? reject;
  @override
  Future<ScheduleData> fetchSchedule() {
    count++;
    return respond();
  }

  @override
  String exportCookiesJson() => '{"test":{"new":"session"}}';
  @override
  Future<CaptchaChallenge> fetchCaptcha() async =>
      CaptchaChallenge(uid: '${++challenges}', imageBytes: Uint8List(1));
  @override
  Future<void> login({
    required String username,
    required String password,
    required String captchaUid,
    required String answer,
  }) async {
    submissions++;
    if (reject != null) throw reject!;
  }
}

class _Power extends ElectricityApi {
  _Power(this.respond);
  final Future<void> Function() respond;
  int count = 0;
  @override
  Future<RoomRef> findRoom(String roomNo, {String? buildFilter}) async => _room;
  @override
  Future<ElectricityBalance> queryBalance(RoomRef room) async {
    count++;
    await respond();
    return ElectricityBalance(
      degree: '15',
      room: room,
      fetchedAt: _day.add(Duration(minutes: count)),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SettingsStore store;
  late SharedPreferences prefs;
  late FakeCredentialStore credentials;
  final widgets = WidgetPublisher(enabled: false);
  const cookies = '{"test":{"old":"session"}}';
  Future<SettingsStore> another() async {
    final copy = SettingsStore(prefs, credentials);
    await copy.load();
    addTearDown(copy.dispose);
    return copy;
  }

  ScheduleService service(_Portal api) => ScheduleService(
    store: store,
    widgets: widgets,
    clock: () => _day,
    apiFactory: () => api,
  );
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    credentials = FakeCredentialStore();
    prefs = await SharedPreferences.getInstance();
    store = await another();
    await store.saveSetup(
      account: 'fixture',
      password: 'dummy',
      roomNo: _room.roomNo,
    );
    credentials.cookies = cookies;
  });

  test('empty and truncated portal results protect raw data, edits, cookies and history', () async {
    final old = _data(6, offset: -2);
    await store.saveSchedule(old);
    await store.saveEdits(
      store.edits.hide(store.schedule!.courses.first.editId),
    );
    final snapshot = prefs.getString(SettingsStore.scheduleKey);
    for (final next in [_data(0), _data(3), _data(6, weeks: 1)]) {
      await expectLater(
        store.saveSchedule(next, cookies: 'replacement'),
        throwsA(isA<ScheduleReviewRequired>()),
      );
      expect(prefs.getString(SettingsStore.scheduleKey), snapshot);
      expect(store.schedule!.courses, hasLength(5));
      expect(store.originalSchedule, same(old));
      expect(credentials.cookies, cookies);
      expect(store.changeHistory, isEmpty);
    }
    await store.saveSchedule(_data(5));
    expect(store.originalSchedule!.courses, hasLength(5));
  });

  testWidgets(
    'manual review shows removed classes, cancellation is safe and explicit approval saves once',
    (tester) async {
      await store.saveSchedule(_data(4, offset: -2));
      final api = _Portal(() async => _data(1));
      final sync = service(api);
      await sync.begin();
      addTearDown(sync.end);
      late ScheduleReviewRequired review;
      try {
        await sync.trySilentSync();
        fail('review expected');
      } on ScheduleReviewRequired catch (e) {
        review = e;
      }
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      final context = tester.element(find.byType(Scaffold));
      final cancelled = reviewSchedule(context, review);
      await tester.pumpAndSettle();
      expect(find.textContaining('课程2'), findsOneWidget);
      await tester.tap(find.text('保留原课表'));
      await tester.pumpAndSettle();
      expect(await cancelled, isFalse);
      expect(store.schedule!.courses, hasLength(4));
      expect(credentials.cookies, cookies);
      final approved = reviewSchedule(context, review);
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认覆盖'));
      await tester.pumpAndSettle();
      expect(await approved, isTrue);
      await sync.confirm(review);
      expect(store.schedule!.courses, hasLength(1));
      expect(store.changeHistory.single.changes, hasLength(3));
      expect(credentials.cookies, contains('new'));
      expect(api.count, 1);
      await expectLater(sync.confirm(review), throwsStateError);
    },
  );

  test(
    'intervening timetable or identity changes invalidate confirmation',
    () async {
      await store.saveSchedule(_data(5, offset: -3));
      final sync = service(_Portal(() async => _data(0)));
      await sync.begin();
      addTearDown(sync.end);
      late ScheduleReviewRequired review;
      try {
        await sync.trySilentSync();
        fail('review expected');
      } on ScheduleReviewRequired catch (e) {
        review = e;
      }
      final worker = await another();
      await worker.saveSchedule(_data(4, offset: -2));
      await expectLater(sync.confirm(review), throwsStateError);
      await worker.updatePassword('replacement');
      await expectLater(sync.confirm(review), throwsStateError);
      expect(credentials.cookies, isNull);
      expect(worker.originalSchedule!.courses, hasLength(4));
    },
  );

  test('worker guards empty results and shares daily throttle, manual sync remains available', () async {
    await store.saveSchedule(_data(4, offset: -2));
    final api = _Portal(() async => _data(0));
    final worker = await another();
    await runBackgroundRefresh(
      worker,
      clock: () => _day,
      scheduleApi: () => api,
      electricityApi: () => _Power(() async {}),
    );
    expect(worker.originalSchedule!.courses, hasLength(4));
    expect(credentials.cookies, cookies);
    expect(
      (await RefreshDiagnostics.read(credentials: credentials))
          .schedule
          .attemptOutcome,
      RefreshOutcome.service,
    );
    final sync = service(api);
    expect(await sync.maybeDailySilentSync(), isFalse);
    expect(api.count, 1);
    await sync.begin();
    addTearDown(sync.end);
    await expectLater(
      sync.trySilentSync(),
      throwsA(isA<ScheduleReviewRequired>()),
    );
    expect(api.count, 2);
  });

  test(
    'manual tap joins a daily result needing approval without fetching twice',
    () async {
      await store.saveSchedule(_data(5, offset: -2));
      final api = _Portal(() async => _data(0));
      final sync = service(api);
      final daily = sync.maybeDailySilentSync();
      final manual = sync.joinDailySync((review) async {
        expect(store.originalSchedule!.courses, hasLength(5));
        expect(review.incoming.courses, isEmpty);
        expect(credentials.cookies, cookies);
        return true;
      });
      expect(await daily, isFalse);
      expect(await manual, isTrue);
      expect(api.count, 1);
      expect(store.originalSchedule!.courses, isEmpty);
      expect(credentials.cookies, contains('new'));
    },
  );

  test('manual, daily and worker share one portal claim and a changed revision can proceed', () async {
    final entered = Completer<void>();
    final gate = Completer<ScheduleData>();
    final api = _Portal(() {
      entered.complete();
      return gate.future;
    });
    final sync = service(api);
    final first = sync.maybeDailySilentSync();
    final second = sync.maybeDailySilentSync();
    await entered.future;
    final worker = await another();
    await runBackgroundRefresh(
      worker,
      clock: () => _day,
      scheduleApi: () => api,
      electricityApi: () => _Power(() async {}),
    );
    await expectLater(sync.begin(), throwsA(isA<ScheduleBusyException>()));
    expect(api.count, 1);
    await store.updatePassword('replacement');
    final other = await store.claimRefresh(
      schedule: true,
      expectedRevision: store.revision,
    );
    expect(other, isNotNull);
    gate.complete(_data(4));
    expect(await Future.wait([first, second]), [false, false]);
    expect(await store.ownsRefresh(other!), isTrue);
    await store.releaseRefresh(other);
    expect(store.originalSchedule, isNull);
    expect(store.scheduleAutoSyncAttempt, isNull);
  });

  test('manual cookie fetches coalesce and failed manual work never consumes the daily slot', () async {
    final api = _Portal(() async => throw const ScheduleMaintenanceException());
    final sync = service(api);
    await sync.begin();
    final first = sync.trySilentSync();
    final second = sync.trySilentSync();
    expect(first, same(second));
    await expectLater(first, throwsA(isA<ScheduleMaintenanceException>()));
    expect(await sync.maybeDailySilentSync(), isFalse);
    expect(store.scheduleAutoSyncAttempt, isNull);
    expect(api.count, 1);
    await sync.end();
    expect(await sync.maybeDailySilentSync(), isFalse);
    expect(api.count, 2);
    expect(api.challenges, 0);
    expect(store.scheduleAutoSyncAttempt, _day);
  });

  test('expired session can renew, only captcha rejection retries, password suppresses repeated silent logins', () async {
    const channel = MethodChannel('newclass/native');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => ['3+5=']);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final api = _Portal(
      () async => throw const ScheduleSessionExpiredException(),
    )..reject = const CaptchaRejectedException();
    final sync = service(api);
    expect(await sync.maybeDailySilentSync(), isFalse);
    expect(api.submissions, ScheduleService.maxCaptchaAttempts);
    expect(api.challenges, api.submissions);
    api.reject = const PasswordRejectedException();
    final tomorrow = _day.add(const Duration(days: 1));
    expect(await sync.maybeDailySilentSync(now: tomorrow), isFalse);
    expect(api.submissions, ScheduleService.maxCaptchaAttempts + 1);
    expect(store.passwordRejected, isTrue);
    expect(
      await sync.maybeDailySilentSync(
        now: tomorrow.add(const Duration(days: 1)),
      ),
      isFalse,
    );
    expect(api.submissions, ScheduleService.maxCaptchaAttempts + 1);
    await store.updatePassword('updated');
    expect(store.passwordRejected, isFalse);
  });

  test('classifies HTML, HTTP status, timeout and CAS failures without leaking response text', () async {
    late Future<http.Response> Function() respond;
    final api = ScheduleApi(
      clock: () => _day,
      session: CookieSession(
        client: MockClient((request) async {
          if (request.url.path == '/') return http.Response('', 200);
          return respond();
        }),
      ),
    );
    addTearDown(api.close);
    for (final (status, text, error) in [
      (401, '', isA<ScheduleSessionExpiredException>()),
      (200, '请重新登录', isA<ScheduleSessionExpiredException>()),
      (200, '教务系统维护中 login', isA<ScheduleMaintenanceException>()),
      (503, 'service', isA<ScheduleMaintenanceException>()),
    ]) {
      respond = () async => http.Response.bytes(utf8.encode(text), status);
      await expectLater(api.fetchSchedule(), throwsA(error));
    }
    respond = () async => throw TimeoutException('private');
    await expectLater(
      api.fetchSchedule(),
      throwsA(isA<ScheduleNetworkException>()),
    );
    for (final (code, error) in [
      ('PASSERROR', isA<PasswordRejectedException>()),
      ('CODEFALSE', isA<CaptchaRejectedException>()),
      ('MAINTENANCE', isA<ScheduleMaintenanceException>()),
      ('UNKNOWN', isA<LoginException>()),
    ]) {
      respond = () async => http.Response(
        jsonEncode({
          'data': {'code': code},
          'meta': {'message': 'private'},
        }),
        200,
      );
      await expectLater(
        api.login(
          username: 'demo',
          password: 'dummy',
          captchaUid: 'test',
          answer: '8',
        ),
        throwsA(
          allOf(
            error,
            predicate<Object>((e) => !e.toString().contains('private')),
          ),
        ),
      );
    }
  });

  test('electricity-only worker skips schedule, merges with ongoing room lookup even after resolution', () async {
    final gate = Completer<void>();
    final entered = Completer<void>();
    final power = _Power(() {
      entered.complete();
      return gate.future;
    });
    final service = ElectricityService(
      api: power,
      store: store,
      widgets: widgets,
    );
    final first = service.refresh();
    await entered.future;
    final second = service.refresh();
    final worker = await another();
    var portals = 0;
    await runBackgroundRefresh(
      worker,
      electricityOnly: true,
      clock: () => _day,
      scheduleApi: () {
        portals++;
        return _Portal(() async => _data(2));
      },
      electricityApi: () => power,
    );
    expect(power.count, 1);
    gate.complete();
    expect(await first, same(await second));
    expect(store.electricityHistory.readings, hasLength(1));
    await runBackgroundRefresh(
      worker,
      electricityOnly: true,
      clock: () => _day,
      scheduleApi: () {
        portals++;
        return _Portal(() async => _data(2));
      },
      electricityApi: () => _Power(() async {}),
    );
    expect(portals, 0);
    expect(
      (await RefreshDiagnostics.read(credentials: credentials))
          .schedule
          .checked,
      isNull,
    );
  });

  test('same number in another building invalidates old power result and releases only its own token', () async {
    await store.setResolvedRoom(_room);
    final gate = Completer<void>();
    final entered = Completer<void>();
    final power = _Power(() {
      entered.complete();
      return gate.future;
    });
    final service = ElectricityService(
      api: power,
      store: store,
      widgets: widgets,
    );
    final first = service.refresh();
    await entered.future;
    final worker = await another();
    final other = RoomRef.fromJson({..._room.toJson(), 'buildid': 'different'});
    await worker.setResolvedRoom(other);
    final claim = await worker.claimRefresh(
      schedule: false,
      expectedRevision: worker.revision,
    );
    gate.complete();
    await expectLater(first, throwsA(isA<ElectricityException>()));
    expect(await worker.ownsRefresh(claim!), isTrue);
    await worker.releaseRefresh(claim);
    expect(store.balance, isNull);
    expect(store.resolvedRoom!.buildid, 'different');
  });
}
