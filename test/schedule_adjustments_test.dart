import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/schedule/schedule_adjustments.dart';
import 'package:newclass/core/schedule/schedule_edits.dart';
import 'package:newclass/core/schedule/schedule_preferences.dart';
import 'package:newclass/core/schedule/schedule_statistics.dart';
import 'package:newclass/core/schedule/today_agenda.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/features/schedule/schedule_export.dart';
import 'package:newclass/features/schedule/schedule_preferences.dart';
import 'package:newclass/features/schedule/schedule_tools.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

DateTime _day(int day) => DateTime(2025, 9, day);
ScheduleAdjustment _rule(int day, [int? from]) =>
    ScheduleAdjustment(_day(day), source: from == null ? null : _day(from));

const _monday = Course(
  name: '数学',
  day: 1,
  sections: [1, 2],
  weeks: [],
  timeRange: '08:00-09:40',
);
const _saturday = Course(
  name: '物理',
  day: 6,
  sections: [1, 2],
  weeks: [2],
  timeRange: '08:00-09:40',
);
ScheduleData _data({
  int version = 1,
  int term = 1,
  List<Course> courses = const [_monday, _saturday],
}) => ScheduleData(
  semester: '2025-2026-$term',
  timeModeId: 'test',
  weekdays: ScheduleData.weekdayNames,
  slots: const [
    ScheduleSlot(label: '1,2节', sections: [1, 2], timeRange: '08:00-09:40'),
  ],
  courses: courses,
  notes: const [],
  fetchedAt: _day(version),
  weekCount: 2,
);

class _Widgets extends WidgetPublisher {
  _Widgets() : super(enabled: false);
  late Map<String, dynamic> sent;
  @override
  Future<void> publishSchedule({
    required ScheduleData? schedule,
    required DateTime? semesterStart,
    DateTime? now,
  }) async {
    sent = ScheduleWidgetData.build(
      schedule: schedule,
      semesterStart: semesterStart,
      now: _day(13),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  late FakeCredentialStore credentials;
  late SettingsStore store;
  late _Widgets widgets;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    credentials = FakeCredentialStore()..account = 'mock-adjust-a';
    widgets = _Widgets();
    store = SettingsStore(prefs, credentials, widgets: widgets);
    await store.load();
    await store.saveSchedule(_data());
    await store.setSemesterStart(_day(1));
  });

  test('跨周补课与停课共用调休前课表，组件、当日、统计与导出一致，教务缓存不变', () async {
    final raw = prefs.getString(SettingsStore.scheduleKey);
    final original = store.originalSchedule;
    final next = store.edits.adjust(_rule(1)).adjust(_rule(13, 1));
    final preview = store.previewEdits(next);
    expect(store.schedule!.coursesFor(week: 1), hasLength(1));
    expect(prefs.containsKey(store.scheduleEditsKey), isFalse);
    await store.saveEdits(next);
    final data = store.schedule!;
    expect(data.toJson(), preview.toJson());
    expect(store.originalSchedule, same(original));
    expect(prefs.getString(SettingsStore.scheduleKey), raw);
    expect(store.changeHistory, isEmpty);
    expect(data.coursesFor(week: 1), isEmpty);
    expect(data.coursesFor(week: 2, day: 1).single.weeks, [2]);
    final copy = data.coursesFor(week: 2, day: 6).single;
    expect(copy.makeupFrom, _day(1));
    expect(copy.weeks, [2]);
    expect(copy.name, '数学');
    expect(
      () => store.edits.move(copy, 2, copy.copyWith(day: 3)),
      throwsArgumentError,
    );
    expect(
      TodayAgenda(
        schedule: data,
        semesterStart: _day(1),
        now: _day(1),
      ).nextClassDate,
      _day(8),
    );
    expect(
      TodayAgenda(
        schedule: data,
        semesterStart: _day(1),
        now: _day(13),
      ).today.single.course,
      same(copy),
    );
    expect(
      ScheduleStatistics(
        schedule: data,
        semesterStart: _day(1),
        now: _day(14),
      ).total.sessions,
      2,
    );
    final courses = widgets.sent['courses'] as List;
    expect(courses.map((c) => c['day']), [1, 6]);
    expect(courses.every((c) => c['weeks'].single == 2), isTrue);
    final calendar = utf8.decode(scheduleCalendar(data, _day(1)));
    expect(calendar, contains('DTSTART:20250913T000000Z'));
    expect(calendar, isNot(contains('20250901T000000Z')));
    expect(calendar, isNot(contains('物理')));
    expect(
      calendar.split('\r\n').where((s) => s.startsWith('UID:')).toSet(),
      hasLength(2),
    );
    expect((await scheduleWeekImage(data, _day(1), 2)).take(4), [
      137,
      80,
      78,
      71,
    ]);
    await store.undoScheduleEdit();
    expect(store.edits.isEmpty, isTrue);
    expect(prefs.containsKey(store.scheduleEditsKey), isFalse);
    expect((widgets.sent['courses'] as List).last['name'], '物理');
  });

  test('同周互换、重复覆盖和末周最后一节不会丢失周数或递归复制', () async {
    final next = store.edits
        .adjust(_rule(13, 8))
        .adjust(_rule(8, 13))
        .adjust(_rule(13, 8));
    await store.saveEdits(next);
    expect(store.edits.adjustments, hasLength(2));
    expect(store.schedule!.coursesFor(week: 2, day: 1).single.name, '物理');
    expect(store.schedule!.coursesFor(week: 2, day: 6).single.name, '数学');
    await store.saveEdits(
      store.edits.adjust(_rule(13)).adjust(_rule(8)).adjust(_rule(1)),
    );
    expect(store.schedule!.courses, isEmpty);
    expect(store.maxWeek, 2);
    await store.saveEdits(
      store.edits.undoAdjustment(DateTime(2025, 9, 13, 12)),
    );
    expect(store.schedule!.courses.single.name, '物理');
    expect(store.edits.adjustments, hasLength(2));
  });

  test('排除隐藏和教务停课，保留单次调课、自定义课程以及作息，重算不会叠加', () async {
    final original = store.schedule!.courses.last;
    await store.saveEdits(
      store.edits
          .move(original, 2, original.copyWith(day: 1, weeks: [1]))
          .hide(store.schedule!.courses.first.editId)
          .add(_monday.copyWith(name: '讲座', weeks: [1]))
          .add(_monday.copyWith(name: '取消', flag: '停课'))
          .adjust(_rule(14, 1)),
    );
    await store.saveSchedulePreferences(
      const SchedulePreferences(
        mode: BellMode.custom,
        profiles: {
          BellMode.custom: {'1,2': '08:30-10:10'},
        },
      ),
    );
    await store.saveSchedule(
      _data(
        version: 2,
        courses: [
          _monday,
          _saturday.copyWith(room: '新教室'),
        ],
      ),
    );
    final copies = store.schedule!.coursesFor(week: 2, day: 7);
    expect(copies.map((c) => c.name), ['物理', '讲座']);
    expect(copies.first.room, '新教室');
    expect(copies.first.movedFromWeek, 2);
    expect(copies.every((c) => c.timeRange == '08:30-10:10'), isTrue);
    expect(store.schedule!.coursesFor(week: 2, day: 6), isEmpty);
    expect(store.edits.dayAdjusted(_day(1), 2, 2, 7), isTrue);
    final loaded = SettingsStore(prefs, credentials);
    await loaded.load();
    expect(loaded.schedule!.toJson(), store.schedule!.toJson());
  });

  test('调整生效后课程编辑在补课日检测新增冲突，不重复提示既有冲突', () async {
    await store.saveEdits(
      store.edits.adjust(_rule(1)).adjust(_rule(13, 1)).adjust(_rule(14, 1)),
    );
    final next = store.edits.add(
      _monday.copyWith(
        name: '选修',
        weeks: [1],
        sections: [3],
        timeRange: '09:10-10:30',
      ),
    );
    final conflicts = store.conflictsFor(next);
    expect(conflicts, hasLength(2));
    expect(conflicts.first, contains('第 2 周'));
    expect(conflicts.join(), contains('星期六'));
    expect(conflicts.join(), contains('星期日'));
    await store.saveEdits(next);
    expect(
      store.conflictsFor(store.edits.add(_monday.copyWith(day: 4))),
      isEmpty,
    );
    expect(
      store.conflictsFor(store.edits.undoAdjustment(_day(1))).single,
      contains('星期一'),
    );
  });

  test('账号与学期隔离，历史和返回学期使用各自开学日与调休', () async {
    await store.saveEdits(store.edits.adjust(_rule(1)));
    final key = store.scheduleEditsKey;
    await store.saveSchedule(_data(version: 2, term: 2));
    expect(store.edits.adjustments, isEmpty);
    expect(store.scheduleArchives.single.schedule.coursesFor(week: 1), isEmpty);
    await store.updateAccount('mock-adjust-b');
    await store.saveSchedule(_data(version: 3));
    expect(store.scheduleEditsKey, isNot(key));
    expect(store.scheduleArchives, isEmpty);
    expect(store.schedule!.coursesFor(week: 1), isNotEmpty);
    await store.updateAccount('mock-adjust-a');
    await store.saveSchedule(_data(version: 4));
    expect(store.scheduleEditsKey, key);
    expect(store.semesterStart, _day(1));
    expect(store.schedule!.coursesFor(week: 1), isEmpty);
    await store.setSemesterStart(_day(8));
    expect(store.schedule!.coursesFor(week: 1), isNotEmpty);
    await store.setSemesterStart(_day(1));
    expect(store.schedule!.coursesFor(week: 1), isEmpty);
  });

  test('开学日前后越界、同日与过期预览拒绝写入，损坏条目逐项跳过', () async {
    expect(
      () => ScheduleAdjustment(_day(1), source: DateTime(2025, 9, 1, 13)),
      throwsArgumentError,
    );
    for (final rule in [_rule(0), _rule(15), _rule(1, 0), _rule(1, 15)]) {
      await expectLater(
        store.saveEdits(store.edits.adjust(rule)),
        throwsArgumentError,
      );
    }
    expect(store.edits.isEmpty, isTrue);
    final damaged = ScheduleEdits.fromJson({
      'adjustments': [
        _rule(1).toJson(),
        {'target': '2025-09-08'},
        {'target': '2025-09-09', 'source': '2025-02-31'},
        {'target': '2025-09-10', 'source': '2025-09-10'},
        true,
        null,
      ],
    });
    expect(damaged.adjustments.keys, [_day(1)]);
    final stale = SettingsStore(prefs, credentials);
    await stale.load();
    await store.setSemesterStart(_day(8));
    await expectLater(
      stale.saveEdits(stale.edits.adjust(_rule(1))),
      throwsStateError,
    );
    await stale.reloadCaches();
    await store.saveEdits(store.edits.adjust(_rule(8)));
    await expectLater(
      stale.saveEdits(stale.edits.adjust(_rule(9))),
      throwsStateError,
    );
    await stale.reloadCaches();
    expect(stale.edits.adjustments.keys, [_day(8)]);
  });

  testWidgets('在停课日新增课程前提示，确认后会更新以当天为来源的补课', (tester) async {
    await store.saveEdits(store.edits.adjust(_rule(1)).adjust(_rule(13, 1)));
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: store,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => openScheduleEditor(context, week: 1, day: 1),
                child: const Text('新增'),
              ),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tap('新增');
    await tap('自习');
    await tap('保存');
    expect(find.textContaining('仍按调休安排显示'), findsOneWidget);
    expect(find.textContaining('星期六'), findsOneWidget);
    await tap('取消');
    expect(store.edits.added, isEmpty);
    await tap('保存');
    await tap('仍然保存');
    expect(store.schedule!.coursesFor(week: 1), isEmpty);
    expect(store.schedule!.coursesFor(week: 2, day: 6).map((c) => c.name), [
      '数学',
      '自习',
    ]);
  });

  testWidgets('设置页预览冲突可取消、确认后补课不可再次调课，并可单独撤销', (tester) async {
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: store,
        child: const MaterialApp(home: SchedulePreferencesPage()),
      ),
    );
    Future<void> tap(String text) async {
      await tester.tap(find.text(text).last);
      await tester.pumpAndSettle();
    }

    await tap('调休与补课');
    Future<void> preview() async {
      await tap('按另一天补课');
      await tap('13');
      await tap('OK');
      await tap('1');
      await tap('OK');
      expect(find.textContaining('与原安排时间冲突'), findsOneWidget);
    }

    await preview();
    await tap('取消');
    expect(store.edits.isEmpty, isTrue);
    await preview();
    await tap('确认保存');
    final copy = store.schedule!.coursesFor(week: 2, day: 6).single;
    expect(copy.makeupFrom, _day(1));
    await tap('撤销');
    await tap('确认撤销');
    expect(store.edits.isEmpty, isTrue);
    await tap('按日期停课');
    await tap('1');
    await tap('OK');
    await tap('确认保存');
    expect(store.schedule!.coursesFor(week: 1), isEmpty);
    await store.saveEdits(store.edits.adjust(_rule(13, 1)));
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: store,
        child: MaterialApp(
          key: const ValueKey('makeup-actions'),
          home: Scaffold(
            body: CourseActions(
              course: store.schedule!.coursesFor(week: 2, day: 6).single,
              week: 2,
            ),
          ),
        ),
      ),
    );
    expect(find.text('单次调课'), findsNothing);
    expect(find.textContaining('按 9 月 1 日的课表补课'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
