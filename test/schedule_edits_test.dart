import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/schedule/schedule_edits.dart';
import 'package:newclass/features/schedule/schedule_export.dart';
import 'package:newclass/features/schedule/schedule_layout.dart';

const _lesson = Course(
  name: '实践课',
  day: 1,
  sections: [1, 2, 3, 4],
  weeks: [1, 3],
  room: '101',
  timeLabel: '1,2节',
  timeRange: '08:00-09:40',
);
const _slots = [
  ScheduleSlot(label: '1,2节', sections: [1, 2], timeRange: '08:00-09:40'),
  ScheduleSlot(label: '3,4节', sections: [3, 4], timeRange: '10:00-11:40'),
];
final _start = DateTime(2026, 9, 7);
ScheduleData _raw([List<Course> courses = const [_lesson]]) => ScheduleData(
  semester: '2026-2027-1',
  timeModeId: '1',
  weekdays: ScheduleData.weekdayNames,
  slots: _slots,
  courses: courses,
  notes: const [],
  fetchedAt: _start,
);
ScheduleEdits _reload(ScheduleEdits edits) =>
    ScheduleEdits.fromJson(jsonDecode(jsonEncode(edits.toJson())));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const empty = ScheduleEdits();
  test('invalid saved moves fail during decoding before schedule merge', () {
    expect(
      () => ScheduleEdits.fromJson({
        'moves': {
          'course': {
            '1': {'weeks': []},
          },
        },
      }),
      throwsFormatException,
    );
  });
  test(
    'cross-slot correction leaves the source and explicit clocks intact',
    () {
      final raw = _raw([
        _lesson,
        _lesson.copyWith(name: '实验', timeRange: '08:30-11:00'),
      ]);
      final result = empty.apply(raw);
      expect(result.courses.first.timeRange, '08:00-11:40');
      expect(result.courses.first.timeLabel, '第1-4节');
      expect(result.courses.last.timeRange, '08:30-11:00');
      expect(raw.courses.first.timeRange, '08:00-09:40');
    },
  );
  test(
    'rename, color and notes survive sync without pinning room or weeks',
    () {
      final raw = _raw();
      final c = empty.apply(raw).courses.single;
      final edited = _reload(
        empty.update(
          raw,
          c.copyWith(name: '学习', note: '带电脑', colorValue: courseSwatches[1].$2),
        ),
      );
      final refreshed = _raw([
        _lesson.copyWith(room: '302', teacher: '新教师', weeks: [2, 4]),
      ]);
      final merged = ScheduleData.fromJson(edited.apply(refreshed).toJson());
      final updated = merged.courses.single;
      expect(updated.name, '学习');
      expect(updated.room, '302');
      expect(updated.teacher, '新教师');
      expect(updated.weeks, [2, 4]);
      expect(updated.note, '带电脑');
      expect(updated.colorValue, courseSwatches[1].$2);
      expect(edited.apply(_raw([])).courses, isEmpty);
      expect(edited.reset(updated.editId).isEmpty, isTrue);
    },
  );
  test(
    'identical titles at the same time with disjoint weeks stay distinct',
    () {
      final a = _lesson.copyWith(weeks: [1]);
      final b = _lesson.copyWith(weeks: [2]);
      final raw = _raw([a, b]);
      final id = empty.apply(raw).courses.first.editId;
      final hidden = _reload(empty.hide(id));
      expect(hidden.apply(_raw([b, a])).courses.single.weeks, [2]);
      expect(hidden.restore(id).apply(raw).courses, hasLength(2));
    },
  );
  test(
    'moving the only occurrence creates no every-week ghost or shortened term',
    () {
      final raw = _raw([
        _lesson.copyWith(weeks: [17]),
      ]);
      final c = empty.apply(raw).courses.single;
      final moved = _reload(
        empty.move(c, 17, c.copyWith(weeks: [2], day: 3, sections: [3, 4])),
      );
      final merged = moved.apply(raw);
      expect(merged.maxWeek, 17);
      expect(merged.coursesFor(week: 17), isEmpty);
      expect(
        merged.coursesFor(week: 2, day: 3).single.timeRange,
        '10:00-11:40',
      );
      expect(merged.courses.single.movedFromWeek, 17);
      expect(moved.hide(c.editId).apply(raw).courses, isEmpty);
      expect(moved.hide(c.editId).apply(raw).maxWeek, 17);
      expect(moved.undoMove(c.editId, 17).apply(raw).courses.single.weeks, [
        17,
      ]);
    },
  );
  test('empty term accepts weekly activity, per-week changes and deletion', () {
    final raw = _raw([]);
    final edits = empty.add(
      const Course(name: '自习', day: 2, sections: [3, 4], weeks: []),
    );
    final c = edits.apply(raw).courses.single;
    final moved = _reload(
      edits.move(c, 5, c.copyWith(day: 4, weeks: [5], room: '图书馆')),
    );
    final renamed = moved.update(null, c.copyWith(name: '社团', note: '讨论'));
    final merged = renamed.apply(raw);
    expect(merged.coursesFor(week: 5, day: 2), isEmpty);
    expect(merged.coursesFor(week: 5, day: 4).single.name, '社团');
    expect(merged.coursesFor(week: 5, day: 4).single.note, '讨论');
    expect(merged.coursesFor(week: 6, day: 2).single.room, isEmpty);
    expect(renamed.delete(c.editId).isEmpty, isTrue);
  });
  test(
    'overlapping courses use separate columns throughout a continuous course',
    () {
      final layout = layoutScheduleDay(1, [
        _lesson,
        _lesson.copyWith(sections: [1]),
        _lesson.copyWith(sections: [3, 4]),
      ], _slots);
      final long = layout.singleWhere((p) => p.course == _lesson);
      expect((long.start, long.end, long.columns), (0, 1, 2));
      expect(
        layout.where((p) => p != long).every((p) => p.column != long.column),
        isTrue,
      );
    },
  );
  test(
    'ICS unfolds escaped Chinese text and preserves exact moved campus times',
    () {
      final note = '${'中文备注' * 20}\nA,B;C\\D';
      final raw = _raw([_lesson.copyWith(note: note)]);
      final c = empty.apply(raw).courses.single;
      final moved = empty.move(c, 1, c.copyWith(weeks: [2], day: 7));
      final bytes = scheduleCalendar(
        moved.apply(raw),
        _start,
        now: DateTime.utc(2026),
      );
      final calendar = utf8.decode(bytes);
      expect(
        calendar.split('\r\n').every((s) => utf8.encode(s).length <= 75),
        isTrue,
      );
      final unfolded = calendar.replaceAll('\r\n ', '');
      expect('BEGIN:VEVENT'.allMatches(unfolded), hasLength(2));
      expect(unfolded, contains('DTSTART:20260920T000000Z'));
      expect(unfolded, contains('DTEND:20260920T034000Z'));
      expect(unfolded, isNot(contains('DTSTART:20260907')));
      expect(unfolded, contains(r'\nA\,B\;C\\D'));
      expect(unfolded, endsWith('END:VCALENDAR\r\n'));
    },
  );
  test('ICS keeps untimed weekly events and excludes hidden items', () {
    final raw = _raw([
      _lesson,
      _lesson.copyWith(
        name: '社团',
        day: 6,
        weeks: [],
        timeRange: '',
        sections: [9, 10],
      ),
    ]);
    final merged = empty.hide(empty.apply(raw).courses.first.editId).apply(raw);
    final text = utf8.decode(scheduleCalendar(merged, _start));
    expect('BEGIN:VEVENT'.allMatches(text), hasLength(3));
    expect(text, contains('DTSTART;VALUE=DATE:20260912'));
    expect(text, isNot(contains('实践课')));
  });
  test(
    'PNG includes seven days, conflict columns and the final slot',
    () async {
      final data = _raw([
        _lesson,
        _lesson.copyWith(name: '讨论'),
        _lesson.copyWith(day: 7, sections: [3, 4]),
      ]);
      final bytes = await scheduleWeekImage(data, _start, 1);
      expect(bytes.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
      final header = ByteData.sublistView(bytes);
      expect(header.getUint32(16), 144 + 244 * 8);
      expect(header.getUint32(20), greaterThanOrEqualTo(188 + 226 * 2));
    },
  );
  test(
    'Android save contract forwards bytes and handles cancellation',
    () async {
      const channel = MethodChannel('newclass/native');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final bytes = Uint8List.fromList([1, 2]);
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'saveExport');
        expect(call.arguments, {'name': '课表.ics', 'bytes': bytes});
        return false;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      expect(await saveScheduleExport('课表.ics', bytes), isFalse);
    },
  );
}
