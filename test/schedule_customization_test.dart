import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/schedule/schedule_archive.dart';
import 'package:newclass/core/schedule/schedule_preferences.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/features/schedule/schedule_layout.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

const _slots = [
  ScheduleSlot(label: '1,2节', sections: [1, 2], timeRange: '08:00-09:40'),
  ScheduleSlot(label: '3,4节', sections: [3, 4], timeRange: '10:00-11:40'),
];
const _course = Course(
  name: '合成课程',
  day: 1,
  weeks: [1, 3],
  sections: [1, 2],
  timeRange: '08:00-09:40',
);
const _fall = '2025-2026-1';
const _spring = '2025-2026-2';
const _summer = SchedulePreferences(
  mode: BellMode.summer,
  profiles: {
    BellMode.summer: {'1,2': '08:30-10:10', '3,4': '10:30-12:10'},
    BellMode.winter: {'1,2': '08:00-09:30', '3,4': '09:40-11:10'},
  },
  weekends: false,
  opacity: .5,
  teacher: true,
  room: false,
  note: false,
);

ScheduleData _data(
  String semester,
  int minute, {
  List<Course> courses = const [_course],
}) => ScheduleData(
  semester: semester,
  timeModeId: 'mock',
  weekdays: ScheduleData.weekdayNames,
  slots: _slots,
  courses: courses,
  notes: const [],
  fetchedAt: DateTime(2025, 9, 1, 10, minute),
);

class _Publisher extends WidgetPublisher {
  _Publisher() : super(enabled: false);
  final snapshots = <Map<String, dynamic>>[];
  @override
  Future<void> publishSchedule({
    required ScheduleData? schedule,
    required DateTime? semesterStart,
    DateTime? now,
  }) async {
    snapshots.add(
      ScheduleWidgetData.build(
        schedule: schedule,
        semesterStart: semesterStart,
        now: DateTime(2025, 9, 2),
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SettingsStore store;
  late SharedPreferences prefs;
  late FakeCredentialStore credentials;
  late _Publisher widgets;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    credentials = FakeCredentialStore()..account = 'synthetic-a';
    widgets = _Publisher();
    store = SettingsStore(prefs, credentials, widgets: widgets);
    await store.load();
    await store.saveSchedule(_data(_fall, 1));
  });

  test('跨学期后台同步按账号保留开学日、编辑、作息和教务变动，历史读取不发布组件', () async {
    final worker = SettingsStore(prefs, credentials, widgets: widgets);
    await worker.load();
    await store.setSemesterStart(DateTime(2025, 9, 2));
    await store.saveSchedule(
      _data(_fall, 2, courses: [_course.copyWith(room: 'A')]),
    );
    await store.saveSchedulePreferences(_summer);
    final c = store.schedule!.courses.single;
    await store.saveEdits(
      store.edits.move(c, 3, c.copyWith(day: 4, weeks: [2])),
    );
    await worker.saveSchedule(_data(_spring, 3));
    await store.reloadCaches();
    expect(store.schedule!.semester, _spring);
    expect(store.changeHistory, isEmpty);
    expect(store.canUndoScheduleEdit, isFalse);
    final published = widgets.snapshots.length;
    final archive = store.scheduleArchives.single;
    expect(archive.semester, _fall);
    expect(archive.semesterStart, DateTime(2025, 9, 1));
    expect(archive.changes.single.changes.single.after!.room, 'A');
    expect(archive.schedule.coursesFor(week: 2).single.day, 4);
    expect(archive.schedule.coursesFor(week: 3), isEmpty);
    final raw = jsonDecode(prefs.getString(store.scheduleArchivesKey)!);
    final reloaded = ScheduleArchive.fromJson(raw[_fall]);
    expect(reloaded.schedule.courses.first.timeRange, '08:30-10:10');
    expect(reloaded.original.courses.single.timeRange, '08:00-09:40');
    expect(widgets.snapshots, hasLength(published));
    expect(widgets.snapshots.last['semester'], _spring);
    expect(store.scheduleArchivesKey, isNot(contains('synthetic-a')));
    await store.updateAccount('synthetic-b');
    expect(store.scheduleArchives, isEmpty);
    expect(store.schedulePreferences.mode, BellMode.school);
    await store.saveSchedule(_data(_fall, 4));
    expect(store.edits.isEmpty, isTrue);
    await store.updateAccount('synthetic-a');
    expect(store.scheduleArchives.map((a) => a.semester), [_spring, _fall]);
    await store.saveSchedule(_data(_fall, 5));
    expect(store.scheduleArchives.single.semester, _spring);
    expect(store.semesterStart, DateTime(2025, 9, 1));
    expect(store.schedule!.coursesFor(week: 2).single.day, 4);
    expect(store.changeHistory, hasLength(1));
    final restarted = SettingsStore(prefs, credentials);
    await restarted.load();
    expect(restarted.semesterStart, DateTime(2025, 9, 1));
    expect(restarted.schedule!.coursesFor(week: 2).single.day, 4);
  });

  test('组件使用作息合并后的跨节时间，手填时间保留，重载和切回教务均不产生变动', () async {
    await store.saveEdits(
      store.edits
          .add(
            _course.copyWith(
              name: '跨节',
              sections: [1, 2, 3, 4],
              timeRange: '08:00-11:40',
            ),
          )
          .add(_course.copyWith(name: '手填', timeRange: '07:20-07:50')),
    );
    await store.saveSchedulePreferences(_summer);
    final snapshot = widgets.snapshots.last['courses'] as List;
    expect(snapshot.first['startTime'], '08:30');
    expect(snapshot[1]['endTime'], '12:10');
    expect(snapshot.last['startTime'], '07:20');
    expect(store.originalSchedule!.slots.first.timeRange, '08:00-09:40');
    await prefs.setString(
      store.schedulePreferencesKey,
      jsonEncode({..._summer.toJson(), 'mode': 'winter'}),
    );
    await store.reloadCaches(publish: true);
    expect(store.schedule!.courses[1].timeRange, '08:00-11:10');
    expect(store.schedulePreferences.teacher, isTrue);
    expect(store.schedulePreferences.weekends, isFalse);
    expect(store.schedulePreferences.opacity, .5);
    await store.saveSchedulePreferences(const SchedulePreferences());
    expect(store.schedule!.courses.first.timeRange, '08:00-09:40');
    expect(store.changeHistory, isEmpty);
    expect(
      SchedulePreferences.ordered(['08:00-10:10', '10:00-12:00']),
      isFalse,
    );
    expect(SchedulePreferences.ordered(['25:00-25:10']), isFalse);
    expect(SchedulePreferences.ordered(['08:00-08:00']), isFalse);
  });

  test('冲突比较实际周次、节次和时间，忽略停课、相邻时间和原有重叠', () async {
    for (final c in [
      _course.copyWith(weeks: [2]),
      _course.copyWith(day: 2),
      _course.copyWith(flag: '停课'),
      _course.copyWith(sections: [3, 4], timeRange: '09:40-10:40'),
    ]) {
      expect(store.conflictsFor(store.edits.add(c)), isEmpty);
    }
    final extra = _course.copyWith(
      name: '选修课',
      weeks: [],
      sections: [3, 4],
      timeRange: '09:00-10:00',
    );
    final edits = store.edits.add(extra);
    expect(store.conflictsFor(edits).single, contains('1、3'));
    await store.saveEdits(edits);
    expect(
      store.conflictsFor(store.edits.add(_course.copyWith(day: 2))),
      isEmpty,
    );
    await store.undoScheduleEdit();
    expect(store.canUndoScheduleEdit, isFalse);
    expect(store.schedule!.courses, hasLength(1));
    final c = store.schedule!.courses.single;
    expect(
      store.conflictsFor(store.edits.move(c, 1, c.copyWith(weeks: [3]))),
      isNotEmpty,
    );
  });

  test('拖动保留节数，超出末节时拒绝，撤销还原本次且保留之前修改', () async {
    await store.saveEdits(
      store.edits.add(_course.copyWith(name: '阅读', day: 4)),
    );
    final c = store.schedule!.courses.first;
    final moved = dragScheduleCourse(
      c,
      week: 1,
      day: 2,
      row: 1,
      slots: _slots,
    )!;
    expect(moved.sections, [3, 4]);
    expect(moved.timeRange, '10:00-11:40');
    expect(
      dragScheduleCourse(
        c.copyWith(sections: [1, 2, 3, 4]),
        week: 1,
        day: 2,
        row: 1,
        slots: _slots,
      ),
      isNull,
    );
    await store.saveEdits(store.edits.move(c, 1, moved));
    expect(store.schedule!.coursesFor(week: 1, day: 2).single.movedFromWeek, 1);
    expect(store.schedule!.coursesFor(week: 3, day: 1).single.name, c.name);
    await store.undoScheduleEdit();
    expect(store.schedule!.coursesFor(week: 1, day: 1).single.name, c.name);
    expect(store.schedule!.courses.last.name, '阅读');
    await store.undoScheduleEdit();
    expect(store.edits.isEmpty, isTrue);
    expect(prefs.containsKey(store.scheduleEditsKey), isFalse);
  });
}
