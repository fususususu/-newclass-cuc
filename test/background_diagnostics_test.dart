import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/background/background_diagnostics.dart';
import 'package:newclass/core/background/background_tasks_io.dart';
import 'package:newclass/core/models/electricity_balance.dart';
import 'package:newclass/core/models/room_ref.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/data/electricity_api.dart';
import 'package:newclass/data/schedule_api.dart';
import 'package:newclass/features/settings/diagnostics.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

const _room = RoomRef(
  roomNo: '612345',
  sysid: 'SYS',
  areaid: 'area',
  districtid: 'district',
  buildid: 'tower',
  floorid: 'level',
  roomid: 'private-id',
  roomName: 'private-name',
  buildName: 'dorm',
  floorName: 'floor',
);

ScheduleData _schedule(DateTime at) => ScheduleData(
  semester: '2026-2027-1',
  timeModeId: '',
  weekdays: ScheduleData.weekdayNames,
  slots: ScheduleSlot.fallback,
  courses: const [],
  notes: const [],
  fetchedAt: at,
);

ElectricityBalance _balance(DateTime at, [String degree = '70']) =>
    ElectricityBalance(degree: degree, fetchedAt: at, room: _room);

class _Schedule extends ScheduleApi {
  _Schedule(this.fetch);
  final Future<ScheduleData> Function() fetch;
  @override
  Future<ScheduleData> fetchSchedule() => fetch();
}

class _Power extends ElectricityApi {
  _Power(this.fetch);
  final Future<ElectricityBalance> Function() fetch;
  @override
  Future<ElectricityBalance> queryBalance(RoomRef room) => fetch();
  @override
  Future<RoomRef> findRoom(String roomNo, {String? buildFilter}) async => _room;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  late FakeCredentialStore credentials;
  late SettingsStore store;
  final at = DateTime(2026, 1, 3, 12, 21);
  DateTime daytime() => DateTime.utc(2026, 12, 15, 4);
  Future<RefreshDiagnostics> read() =>
      RefreshDiagnostics.read(credentials: credentials);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    credentials = FakeCredentialStore();
    store = SettingsStore(prefs, credentials);
    await store.load();
    addTearDown(store.dispose);
  });
  Future<void> configure() async {
    await store.saveSetup(
      account: 'synthetic-user',
      password: 'synthetic-password',
      roomNo: _room.roomNo,
    );
    credentials.cookies = '{"test":{"session":"secret-cookie"}}';
  }

  test(
    'a wake without configuration is neither a query nor a success',
    () async {
      await runBackgroundRefresh(store);
      final data = await read();
      for (final record in [data.schedule, data.power]) {
        expect(record.checked, isNotNull);
        expect(record.outcome, RefreshOutcome.unconfigured);
        expect(record.attempt, isNull);
        expect(record.success, isNull);
      }
      expect(data.syncedAt, isNull);
      expect(data.queriedAt, isNull);
    },
  );

  test(
    'foreground, identical readings and changes have independent timestamps',
    () async {
      await configure();
      await store.saveSchedule(_schedule(at));
      await store.setResolvedRoom(_room);
      await store.setBalance(_balance(at));
      expect((await read()).changedAt, isNull);
      final changed = at.add(const Duration(hours: 3));
      final queried = changed.add(const Duration(hours: 3));
      await store.setBalance(_balance(changed, '68'));
      await store.setBalance(_balance(queried, '68.00'));
      final data = await read();
      expect(data.syncedAt, at);
      expect(data.queriedAt, queried);
      expect(data.changedAt, changed);
      expect(data.schedule.checked, isNull);
      expect(data.power.success, isNull);
    },
  );

  test(
    '00:04 skips only the portal, keeping electricity and morning refresh',
    () async {
      await configure();
      final night = DateTime.utc(2026, 12, 14, 16, 4);
      final morning = DateTime.utc(2026, 12, 14, 22);
      var created = 0;
      Future<void> refresh(DateTime time) => runBackgroundRefresh(
        store,
        clock: () => time,
        scheduleApi: () {
          created++;
          return _Schedule(() async => _schedule(time));
        },
        electricityApi: () => _Power(() async => _balance(time)),
      );
      await refresh(night);
      final paused = await read();
      expect(created, 0);
      expect(paused.schedule.outcome, RefreshOutcome.nightPause);
      expect(paused.schedule.attempt, isNull);
      expect(paused.power.outcome, RefreshOutcome.success);
      await refresh(morning);
      expect(created, 1);
      expect((await read()).schedule.outcome, RefreshOutcome.success);
    },
  );

  test('daily skip and subsequent network failure preserve last successes and omit private text', () async {
    await configure();
    final fetched = daytime().toLocal();
    await runBackgroundRefresh(
      store,
      clock: daytime,
      scheduleApi: () => _Schedule(() async => _schedule(fetched)),
      electricityApi: () => _Power(() async => _balance(at)),
    );
    final first = await read();
    expect(first.power.outcome, RefreshOutcome.success);
    expect(first.schedule.outcome, RefreshOutcome.success);
    expect(first.power.success, at);
    expect(
      first.schedule.success?.millisecondsSinceEpoch,
      fetched.millisecondsSinceEpoch,
    );
    await runBackgroundRefresh(
      store,
      clock: daytime,
      scheduleApi: () => throw StateError('unexpected'),
      electricityApi: () => _Power(
        () async =>
            throw const ElectricityNetworkException('secret-server-error'),
      ),
    );
    final second = await read();
    expect(second.schedule.outcome, RefreshOutcome.notDue);
    expect(second.schedule.success, first.schedule.success);
    expect(second.schedule.attempt, first.schedule.attempt);
    expect(second.power.outcome, RefreshOutcome.network);
    expect(second.power.success, first.power.success);
    expect(second.queriedAt, at);
    final records = prefs
        .getKeys()
        .where((k) => k.startsWith('diagnostics.'))
        .map(prefs.getString)
        .join();
    expect(records, isNotEmpty);
    for (final token in [
      'synthetic-user',
      'synthetic-password',
      'secret-cookie',
      'secret-server-error',
      'private-id',
      'private-name',
      'tower',
    ]) {
      expect(records, isNot(contains(token)));
    }
  });

  test('expired session is classified once a day without blocking electricity or foreground login', () async {
    await configure();
    var count = 0;
    for (var i = 0; i < 2; i++) {
      await runBackgroundRefresh(
        store,
        clock: daytime,
        scheduleApi: () => _Schedule(() async {
          count++;
          throw const ScheduleSessionExpiredException();
        }),
        electricityApi: () =>
            _Power(() async => _balance(at.add(Duration(hours: i)))),
      );
    }
    final data = await read();
    expect(count, 1);
    expect(data.schedule.outcome, RefreshOutcome.notDue);
    expect(data.schedule.attemptOutcome, RefreshOutcome.expired);
    expect(data.schedule.success, isNull);
    expect(store.scheduleAutoSyncAttempt, isNull);
    expect(data.power.outcome, RefreshOutcome.success);
  });

  test('missing session does not count as an attempt and ambiguous rooms do not count as readings', () async {
    await configure();
    credentials.cookies = 'broken';
    await runBackgroundRefresh(
      store,
      clock: daytime,
      electricityApi: () => _Power(
        () async => throw AmbiguousRoomException(_room.roomNo, const []),
      ),
    );
    final data = await read();
    expect(data.schedule.outcome, RefreshOutcome.noSession);
    expect(data.schedule.attempt, isNull);
    expect(data.power.outcome, RefreshOutcome.ambiguousRoom);
    expect(data.queriedAt, isNull);
  });

  test(
    'older response rejected by SettingsStore is not reported as a success',
    () async {
      await configure();
      final latest = DateTime.now();
      final foreground = SettingsStore(prefs, credentials);
      addTearDown(foreground.dispose);
      await foreground.load();
      await runBackgroundRefresh(
        store,
        clock: daytime,
        scheduleApi: () => _Schedule(() async {
          await foreground.saveSchedule(_schedule(latest));
          return _schedule(at);
        }),
        electricityApi: () => _Power(() async => _balance(at)),
      );
      final data = await read();
      expect(data.syncedAt, latest);
      expect(data.schedule.outcome, RefreshOutcome.superseded);
      expect(data.schedule.success, isNull);
    },
  );

  test('same-number room switch during a request discards old history and delayed worker failure', () async {
    await configure();
    await store.setResolvedRoom(_room);
    await store.setBalance(_balance(at));
    final other = RoomRef.fromJson({..._room.toJson(), 'buildid': 'other'});
    final foreground = SettingsStore(prefs, credentials);
    addTearDown(foreground.dispose);
    await foreground.load();
    credentials.cookies = null;
    await runBackgroundRefresh(
      store,
      clock: daytime,
      electricityApi: () => _Power(() async {
        await foreground.setResolvedRoom(other);
        throw const ElectricityNetworkException('ignored');
      }),
    );
    final data = await read();
    expect(data.power.checked, isNull);
    expect(data.queriedAt, isNull);
    expect(data.changedAt, isNull);
    expect(data.schedule.outcome, RefreshOutcome.noSession);
  });

  test('account change invalidates in-flight work and mismatched owner cannot leak sync times', () async {
    await configure();
    final foreground = SettingsStore(prefs, credentials);
    addTearDown(foreground.dispose);
    await foreground.load();
    await runBackgroundRefresh(
      store,
      clock: daytime,
      scheduleApi: () => _Schedule(() async {
        await foreground.updateAccount('new-account');
        return _schedule(at);
      }),
      electricityApi: () => _Power(() async => _balance(at)),
    );
    await SettingsStore.writeSchedule(prefs, _schedule(at), owner: 'foreign');
    final data = await read();
    expect(data.syncedAt, isNull);
    expect(data.schedule.checked, isNull);
    expect(data.power.checked, isNull);
    expect(credentials.cookies, isNull);
  });

  test(
    'legacy cache is readable and malformed dates never become a fresh query',
    () async {
      await configure();
      await SettingsStore.writeSchedule(prefs, _schedule(at));
      expect((await read()).syncedAt, at);
      await store.setResolvedRoom(_room);
      await prefs.setString(
        SettingsStore.scheduleKey,
        jsonEncode({..._schedule(at).toJson(), 'fetchedAt': 'bad'}),
      );
      await prefs.setString(
        SettingsStore.balanceKey,
        jsonEncode({..._balance(at).toJson(), 'fetchedAt': null}),
      );
      await prefs.setString('diagnostics.schedule.v1', 'not-json');
      final data = await read();
      expect(data.syncedAt, isNull);
      expect(data.queriedAt, isNull);
      expect(data.schedule.checked, isNull);
    },
  );

  test(
    'a concurrent daily skip cannot hide the result of an existing attempt',
    () async {
      await configure();
      final worker = RefreshJournal(store, at);
      expect(await worker.beginSchedule(at), isTrue);
      final later = at.add(const Duration(seconds: 2));
      final second = RefreshJournal(store, later);
      expect(await second.beginSchedule(later), isFalse);
      await second.record(schedule: true, outcome: RefreshOutcome.notDue);
      final success = later.add(const Duration(seconds: 1));
      await worker.record(
        schedule: true,
        outcome: RefreshOutcome.success,
        attemptedAt: at,
        succeededAt: success,
      );
      final data = await read();
      expect(data.schedule.checked, later);
      expect(data.schedule.outcome, RefreshOutcome.notDue);
      expect(data.schedule.attemptOutcome, RefreshOutcome.success);
      expect(data.schedule.success, success);
    },
  );

  const channel = MethodChannel('newclass/native');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  testWidgets(
    'system states, five widget counts, guides and settings on narrow large-text screen',
    (tester) async {
      final calls = <String>[];
      var checks = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'openDiagnosticSettings') {
          calls.add(call.arguments['target']);
          return true;
        }
        expect(call.method, 'backgroundDiagnostics');
        checks++;
        return {
          'brand': 'HONOR',
          'exact': false,
          'workState': 'ENQUEUED',
          'nextAt': at.millisecondsSinceEpoch,
          'widgets': {
            'schedule': 1,
            'electricity': 0,
            'combined': 3,
            'tasks': 4,
            'countdown': 5,
            'cat': 2,
          },
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      tester.view.physicalSize = const Size(340, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
            child: const DiagnosticsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(checks, 1);
      await tester.tap(find.text('一键检测'));
      await tester.pumpAndSettle();
      expect(checks, 2);
      Future<void> scroll(Finder target) async {
        await tester.scrollUntilVisible(
          target,
          240,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
      }

      await scroll(find.text('WorkManager 周期任务'));
      expect(find.textContaining('2026-01-03 12:21'), findsOneWidget);
      await scroll(find.text('精确闹钟'));
      expect(find.textContaining('组件刷新可能延迟'), findsOneWidget);
      await tester.tap(find.text('精确闹钟'));
      await tester.pumpAndSettle();
      expect(calls, ['exact']);
      await scroll(find.text('桌面组件'));
      for (final item in [
        '今日课表　1 个',
        '宿舍电量　0 个',
        '组合组件　3 个',
        '待办　4 个',
        '倒计时　5 个',
        '校园橘猫　2 个',
      ]) {
        expect(find.text(item), findsOneWidget);
      }
      await scroll(find.text('荣耀'));
      expect(find.textContaining('关闭自动管理'), findsOneWidget);
      for (final brand in [
        '小米 / Redmi / POCO',
        'OPPO / 一加 / realme',
        'vivo / iQOO',
        '华为',
      ]) {
        expect(find.text(brand), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'resume refreshes permission and handles unavailable settings without showing exception details',
    (tester) async {
      var allowed = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'openDiagnosticSettings') {
          expect(call.arguments['target'], 'exact');
          throw PlatformException(code: 'private-details');
        }
        return {
          'exact': allowed,
          'workState': 'RUNNING',
          'nextAt': at.millisecondsSinceEpoch,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(const MaterialApp(home: DiagnosticsPage()));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('精确闹钟'),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.textContaining('组件刷新可能延迟'), findsOneWidget);
      expect(find.text('正在运行'), findsOneWidget);
      expect(find.textContaining('2026-01-03 12:21'), findsNothing);
      await tester.tap(find.text('精确闹钟'));
      await tester.pumpAndSettle();
      expect(find.textContaining('无法打开'), findsOneWidget);
      expect(find.textContaining('private-details'), findsNothing);
      allowed = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('可用'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'missing platform bridge still displays local cache and unknown system status',
    (tester) async {
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw MissingPluginException(),
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await SettingsStore.writeSchedule(prefs, _schedule(at));
      await tester.pumpWidget(const MaterialApp(home: DiagnosticsPage()));
      await tester.pumpAndSettle();
      expect(find.textContaining('暂时无法检测系统状态'), findsOneWidget);
      expect(find.text('2026-01-03 12:21'), findsOneWidget);
      expect(find.text('无法检测'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );
}
