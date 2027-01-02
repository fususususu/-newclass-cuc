import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/schedule/schedule_changes.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/features/schedule/insights.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

const _lesson = Course(
  name: '大学物理',
  teacher: '王老师',
  room: 'A101',
  day: 1,
  sections: [1, 2],
  weeks: [1, 3, 5, 7],
);
ScheduleData _term(
  int minute, {
  String room = 'A101',
  String semester = '2026-2027-1',
  bool extra = false,
}) => ScheduleData(
  semester: semester,
  timeModeId: '',
  weekdays: ScheduleData.weekdayNames,
  slots: ScheduleSlot.fallback,
  courses: [
    _lesson.copyWith(room: room),
    if (extra) _lesson.copyWith(name: '实验课', day: 2),
  ],
  notes: const [],
  fetchedAt: DateTime(2026, 9, 7, 12, minute),
);

/// 保存时若触发「学期切换需确认」，自动用返回的确认凭据重存，
/// 让本组测试聚焦于历史隔离，而不是确认交互。
Future<void> _saveTerm(SettingsStore store, ScheduleData data) async {
  try {
    await store.saveSchedule(data);
  } on ScheduleReviewRequired catch (review) {
    await store.saveSchedule(data, confirmation: review);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SettingsStore store;
  late SharedPreferences prefs;
  late FakeCredentialStore credentials;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    credentials = FakeCredentialStore()..account = 'demo-account';
    store = SettingsStore(prefs, credentials);
    await store.load();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const home = MethodChannel('home_widget');
    messenger.setMockMethodCallHandler(home, (call) async => true);
    addTearDown(() => messenger.setMockMethodCallHandler(home, null));
  });

  test('本地添加、隐藏和调课不改基线，前后台共用历史，过期写入被拒绝', () async {
    await store.saveSchedule(_term(1));
    final series = store.schedule!.courses.single;
    await store.saveEdits(
      store.edits
          .add(_lesson.copyWith(name: '本地'))
          .move(series, 1, series.copyWith(weeks: [2]))
          .hide(series.editId),
    );
    await store.saveSchedule(_term(2));
    expect(store.changeHistory, isEmpty);
    final worker = SettingsStore(
      prefs,
      credentials,
      widgets: WidgetPublisher(),
    );
    await worker.load();
    final changed = _term(3, room: 'B202', extra: true);
    await Future.wait([
      worker.saveSchedule(changed),
      store.saveSchedule(changed, publisher: WidgetPublisher()),
    ]);
    await worker.saveSchedule(
      _term(1),
      expectedRevision: worker.revision,
      cookies: 'old',
    );
    await store.reloadCaches();
    expect(credentials.cookies, isNull);
    final batch = store.changeHistory.single;
    expect(batch.fetchedAt, changed.fetchedAt);
    expect(batch.changes.first.before!.room, 'A101');
    expect(batch.changes.first.after!.room, 'B202');
    expect(
      store.schedule!.courses.map((e) => e.name),
      unorderedEquals(['本地', '实验课']),
    );
    await worker.saveSchedule(_term(4, room: 'C303', extra: true));
    await store.reloadCaches();
    expect(store.changeHistory.first.changes.single.before!.room, 'B202');
  });

  test('账号与学期隔离、重新登录恢复所属历史，不跨账号对比', () async {
    await store.saveSchedule(_term(1));
    await store.saveSchedule(_term(2, room: 'B'), publisher: WidgetPublisher());
    final worker = SettingsStore(
      prefs,
      credentials,
      widgets: WidgetPublisher(),
    );
    await worker.load();
    await _saveTerm(store, _term(3, semester: '2026-2027-2'));
    expect(store.changeHistory, isEmpty);
    await _saveTerm(store, _term(4));
    expect(store.changeHistory.single.changes.single.after!.room, 'B');
    await store.updateAccount('other-account');
    expect(store.changeHistory, isEmpty);
    await expectLater(
      worker.saveSchedule(_term(5), expectedRevision: worker.revision),
      throwsStateError,
    );
    await store.saveSchedule(_term(5, room: 'C'));
    expect(store.changeHistory, isEmpty);
    await store.saveSchedule(_term(6, room: 'D'), publisher: WidgetPublisher());
    await store.saveSetup(account: 'demo-account', password: 'pw');
    expect(store.changeHistory, isEmpty);
    await store.saveSchedule(_term(7, room: 'X'));
    expect(store.changeHistory.single.changes.single.after!.room, 'B');
    expect(prefs.getKeys().join(','), isNot(contains('demo-account')));
    credentials.account = 'interrupted-switch';
    final restored = SettingsStore(prefs, credentials);
    await restored.load();
    expect(restored.schedule, isNull);
    await restored.saveSchedule(_term(8));
    expect(restored.changeHistory, isEmpty);
  });

  test('旧版原始课表可升级，按批次限长，损坏的一条不影响重载', () async {
    await prefs.setString(
      SettingsStore.scheduleKey,
      jsonEncode(_term(0).toJson()),
    );
    await store.load();
    expect(store.originalSchedule!.courses.single.room, 'A101');
    const limit = ScheduleChangeBatch.historyLimit;
    for (var i = 1; i <= limit + 1; i++) {
      await store.saveSchedule(_term(i, room: 'B$i'));
    }
    expect(store.changeHistory, hasLength(limit));
    expect(store.changeHistory.last.changes.single.after!.room, 'B2');
    final key = prefs.getKeys().singleWhere(
      (k) => k.startsWith('schedule.changes.'),
    );
    await prefs.setStringList(key, prefs.getStringList(key)!..[1] = '{');
    final restored = SettingsStore(prefs, credentials);
    await restored.load();
    expect(restored.changeHistory, hasLength(limit - 1));
    expect(
      restored.changeHistory.first.changes.single.after!.room,
      'B${limit + 1}',
    );
    expect(restored.schedule!.courses.single.room, 'B${limit + 1}');
  });

  testWidgets('变动页和统计页展示空状态、变动详情与有效课表，窄屏大字可滚动', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 650));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Widget page(Widget child) => ChangeNotifierProvider.value(
      value: store,
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 650),
            textScaler: TextScaler.linear(1.8),
          ),
          child: child,
        ),
      ),
    );
    await tester.pumpWidget(page(const ChangesPage()));
    expect(find.text('尚未同步教务课表'), findsOneWidget);
    await store.saveSchedule(_term(1));
    await store.saveSchedule(_term(2, room: 'B202'));
    await tester.pumpAndSettle();
    expect(find.text('换教室'), findsOneWidget);
    expect(find.textContaining('A101'), findsOneWidget);
    expect(find.textContaining('B202'), findsOneWidget);
    await store.saveEdits(
      store.edits.add(_lesson.copyWith(name: '自习活动', weeks: [2])),
    );
    await tester.pumpWidget(page(const StatisticsPage()));
    await tester.pumpAndSettle();
    expect(find.textContaining('学校校历'), findsOneWidget);
    await tester.scrollUntilVisible(find.textContaining('学期共 5 次'), 220);
    await tester.scrollUntilVisible(find.textContaining('自习活动'), 220);
    await tester.scrollUntilVisible(find.text('每周课次趋势'), 220);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
