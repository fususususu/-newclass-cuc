import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/electricity_balance.dart';
import 'package:newclass/core/models/room_ref.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

const _class = Course(
  name: '离散数学',
  day: 1,
  sections: [1, 2],
  weeks: [1, 2],
  timeRange: '08:00-09:40',
  teacher: '示例老师',
  room: '测试楼',
);
ScheduleData _term([String semester = '2026-2027-1']) => ScheduleData(
  semester: semester,
  timeModeId: 'demo',
  weekdays: ScheduleData.weekdayNames,
  slots: ScheduleSlot.fallback,
  courses: const [_class],
  notes: const [],
  fetchedAt: DateTime(2026, 9, 7),
);
RoomRef _room(String building) => RoomRef(
  roomNo: '000',
  sysid: 'demo',
  areaid: 'A',
  districtid: 'D',
  buildid: building,
  floorid: 'F',
  roomid: 'R',
  roomName: '示例',
  buildName: '测试楼',
  floorName: '测试层',
);
ElectricityBalance _reading(String building, int hour, String degree) =>
    ElectricityBalance(
      degree: degree,
      fetchedAt: DateTime(2026, 9, 7, hour),
      room: _room(building),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SettingsStore store;
  late SharedPreferences prefs;
  late FakeCredentialStore credentials;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    credentials = FakeCredentialStore();
    store = SettingsStore(prefs, credentials);
    await store.saveSetup(
      account: 'sample',
      password: 'example',
      roomNo: '000',
    );
  });

  test('school sync preserves local edits per account and semester', () async {
    await store.saveSchedule(_term());
    final id = store.schedule!.courses.single.editId;
    await store.saveEdits(
      store.edits.hide(id).add(_class.copyWith(name: '读书会')),
    );
    final background = SettingsStore(prefs, credentials);
    await background.load();
    await background.saveSchedule(_term());
    expect(background.originalSchedule!.courses.single.name, '离散数学');
    expect(background.schedule!.courses.single.name, '读书会');
    final snapshot = ScheduleWidgetData.build(
      schedule: background.schedule,
      semesterStart: background.semesterStart,
      now: DateTime(2026, 9, 7),
    );
    expect((snapshot['courses'] as List).single['name'], '读书会');
    await store.saveSchedule(_term('2026-2027-2'));
    expect(store.schedule!.courses.single.name, '离散数学');
    await store.updateAccount('sample2');
    await expectLater(
      background.saveSchedule(
        _term(),
        expectedRevision: background.revision,
        cookies: 'stale',
      ),
      throwsStateError,
    );
    expect(credentials.cookies, isNull);
    await store.saveSchedule(_term());
    expect(store.schedule!.courses.single.name, '离散数学');
    await store.updateAccount('sample');
    await store.saveSchedule(_term());
    expect(store.schedule!.courses.single.name, '读书会');
  });

  test('manual timetable survives restarts without a school sync', () async {
    await store.saveEdits(store.edits.add(_class));
    final restored = SettingsStore(prefs, credentials);
    await restored.load();
    expect(restored.originalSchedule, isNull);
    expect(restored.schedule!.courses.single.name, _class.name);
    expect(restored.semesterStart, isNotNull);
    await restored.saveEdits(
      restored.edits.delete(restored.edits.added.keys.single),
    );
    expect(restored.schedule, isNull);
  });

  test('concurrent engines merge unchanged samples and discard stale and previous building readings', () async {
    await store.setResolvedRoom(_room('A'));
    await prefs.setString(
      SettingsStore.balanceKey,
      jsonEncode(_reading('A', 1, '40').toJson()),
    );
    final worker = SettingsStore(prefs, credentials);
    await worker.load();
    await Future.wait([
      store.setBalance(_reading('A', 12, '40.0')),
      worker.setBalance(_reading('A', 16, '29')),
    ]);
    expect(
      await store.setBalance(
        _reading('A', 17, '41'),
        requestedAt: DateTime(2026, 9, 7, 14),
      ),
      isFalse,
    );
    await store.reloadCaches();
    expect(store.electricityHistory.readings.length, 2);
    expect(store.balance!.degree, '29');
    await store.setResolvedRoom(_room('B'));
    expect(await worker.setBalance(_reading('A', 19, '12')), isFalse);
    expect(await store.setBalance(_reading('B', 20, '70')), isTrue);
    await worker.reloadCaches();
    expect(worker.electricityHistory.readings.length, 1);
    expect(worker.electricityHistory.lastChangedAt, isNull);
    await store.updateRoomNo('111');
    expect(store.electricityHistory.readings, isEmpty);
  });

  test(
    'background publishing keeps fresh data and uses the edited timetable',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const home = MethodChannel('home_widget');
      messenger.setMockMethodCallHandler(home, (call) async => true);
      addTearDown(() {
        messenger.setMockMethodCallHandler(home, null);
      });
      final worker = SettingsStore(
        prefs,
        credentials,
        widgets: WidgetPublisher(),
      );
      await worker.load();
      await worker.setResolvedRoom(_room('A'));
      await worker.setBalance(_reading('A', 12, '8.25'));
      await worker.setBalance(_reading('A', 8, '6.50'));
      await worker.reloadCaches(publish: true);
      expect(worker.balance!.degree, '8.25');
      await worker.saveSchedule(_term());
      await worker.saveEdits(
        worker.edits.hide(worker.schedule!.courses.single.editId),
      );
      expect(worker.schedule!.courses, isEmpty);
      await worker.updateRoomNo('111');
      expect(worker.balance, isNull);
    },
  );
}
