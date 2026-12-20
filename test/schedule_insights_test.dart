import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/schedule/schedule_changes.dart';
import 'package:newclass/core/schedule/schedule_edits.dart';
import 'package:newclass/core/schedule/schedule_statistics.dart';

const lesson = Course(
  name: '离散数学',
  teacher: '王老师',
  room: 'A101',
  day: 1,
  sections: [1, 2],
  weeks: [1, 2, 3, 4],
);
const slots = [
  ScheduleSlot(label: '1,2节', sections: [1, 2], timeRange: '8:00-09:40'),
  ScheduleSlot(label: '3,4节', sections: [3, 4], timeRange: '10:00-11:30'),
];
ScheduleData data(
  List<Course> courses, {
  String semester = '2026-2027-1',
  List<ScheduleSlot> periods = slots,
  int weeks = 0,
}) => ScheduleData(
  semester: semester,
  timeModeId: '',
  weekdays: ScheduleData.weekdayNames,
  slots: periods,
  courses: courses,
  notes: const [],
  fetchedAt: DateTime(2026, 9, 7),
  weekCount: weeks,
);

void main() {
  group('教务变动', () {
    test('初次、空学期及切学期均不比较', () {
      expect(scheduleChanges(null, data([lesson])), isEmpty);
      expect(
        scheduleChanges(data([]), data([lesson], semester: '2026-2027-2')),
        isEmpty,
      );
      expect(
        scheduleChanges(data([], semester: ''), data([lesson], semester: '')),
        isEmpty,
      );
    });
    test('重排、重复、连堂拆分与单双周拆分不产生变动', () {
      final before = data([
        lesson.copyWith(sections: [1, 2, 3, 4], timeRange: '08:00-09:40'),
      ]);
      final odd = lesson.copyWith(weeks: [3, 1, 1], name: ' 离散数学 ');
      final even = lesson.copyWith(weeks: [2, 4], sections: [2, 1, 2]);
      final after = data([
        lesson.copyWith(sections: [3, 4]),
        even,
        odd,
        odd,
      ]);
      expect(scheduleChanges(before, after), isEmpty);
      expect(scheduleChanges(after, before), isEmpty);
    });
    test('只合并受影响的分周和连堂，不吞掉其他半堂', () {
      final before = data([
        lesson.copyWith(sections: [1, 2, 3, 4]),
      ]);
      final after = data([
        lesson,
        lesson.copyWith(sections: [3, 4], weeks: [1, 3]),
        lesson.copyWith(sections: [3, 4], weeks: [2, 4], room: 'A103'),
      ]);
      final change = scheduleChanges(before, after).single;
      expect(change.kind, ScheduleChangeKind.room);
      expect(change.before!.weeks, [2, 4]);
      expect(change.after!.sections, [3, 4]);
      expect(change.before!.room, 'A101');
      expect(change.after!.room, 'A103');
      final all = scheduleChanges(
        before,
        data([
          lesson.copyWith(room: 'C'),
          lesson.copyWith(room: 'C', sections: [3, 4]),
        ]),
      );
      expect(all.single.after!.sections, [1, 2, 3, 4]);
    });
    test('跨周、同周时间地点同时变化，缺失周次不跟随其他课误报', () {
      final weekly = lesson.copyWith(name: '每周活动', weeks: []);
      final before = data([lesson, weekly]);
      final moved = lesson.copyWith(
        weeks: [5],
        day: 2,
        room: 'B201',
        flag: 'P',
      );
      final change = scheduleChanges(
        before,
        data([
          lesson.copyWith(weeks: [1, 2, 4]),
          weekly,
          moved,
        ]),
      ).single;
      expect(change.kind, ScheduleChangeKind.moved);
      expect(change.before!.weeks, [3]);
      expect(change.after!.weeks, [5]);
      expect(
        scheduleChanges(
          before,
          data([weekly, lesson.copyWith(timeRange: '08:30-09:50')]),
        ).single.kind,
        ScheduleChangeKind.moved,
      );
    });
    test('同名不同教师分开，双向按地点优先匹配，歧义并列增减', () {
      final other = lesson.copyWith(teacher: '陈老师');
      final second = lesson.copyWith(day: 3, room: 'A102');
      final before = data([lesson, other, second]);
      final changes = scheduleChanges(
        before,
        data([other, second.copyWith(day: 4), lesson.copyWith(day: 2)]),
      );
      expect(changes, hasLength(2));
      for (final change in changes) {
        expect(change.kind, ScheduleChangeKind.moved);
        expect(change.before!.room, change.after!.room);
      }
      final resolved = scheduleChanges(
        before,
        data([
          second.copyWith(day: 5, room: 'B'),
          other,
          lesson.copyWith(day: 2),
        ]),
      );
      expect(resolved, hasLength(2));
      expect(resolved.last.before!.room, 'A102');
      expect(resolved.last.after!.room, 'B');
      final ambiguous = scheduleChanges(
        before,
        data([
          other,
          second.copyWith(day: 5, room: 'B'),
          lesson.copyWith(day: 2, room: 'C'),
        ]),
      );
      expect(
        ambiguous.where((c) => c.kind == ScheduleChangeKind.removed),
        hasLength(2),
      );
      expect(
        ambiguous.where((c) => c.kind == ScheduleChangeKind.added),
        hasLength(2),
      );
      expect(scheduleChanges(data([lesson]), data([other])), hasLength(2));
    });
    test('仅明确停课标记按停课显示，P 和普通移除不推断停课', () {
      final before = data([lesson]);
      expect(
        scheduleChanges(before, data([lesson.copyWith(flag: 'P')])),
        isEmpty,
      );
      expect(
        scheduleChanges(before, data([])).single.kind,
        ScheduleChangeKind.removed,
      );
      for (final c in [
        lesson.copyWith(flag: '停课'),
        lesson.copyWith(name: '离散数学（停课）'),
      ]) {
        final stopped = scheduleChanges(before, data([c])).single;
        expect(stopped.kind, ScheduleChangeKind.cancelled);
        expect(stopped.before!.name, lesson.name);
      }
    });
  });

  group('课程统计', () {
    final start = DateTime(2026, 9, 7);
    ScheduleStatistics stats(
      ScheduleData schedule,
      DateTime now, {
      SchoolTerm? official,
    }) => ScheduleStatistics(
      schedule: schedule,
      semesterStart: start,
      now: now,
      official: official,
    );

    test('去重后分周合并连堂，区分课次、节数、时长，连堂间隔不计', () {
      final table = data([
        lesson,
        lesson,
        lesson.copyWith(weeks: [1, 3], sections: [3, 4]),
        lesson.copyWith(day: 2, weeks: [1], teacher: '陈老师'),
      ]);
      final s = stats(table, DateTime(2026, 9, 7, 10));
      expect(s.total.sessions, 5);
      expect(s.total.sections, 14);
      expect(s.total.minutes, 680);
      expect(s.total.finished, 0);
      expect(s.subjects, hasLength(2));
      expect(s.byWeek.map((w) => w.sessions), [2, 1, 1, 1]);
      final finished = stats(table, DateTime(2026, 9, 7, 11, 30));
      expect(finished.thisWeek.remaining, 1);
      expect(finished.total.finishedSections, 4);
      expect(finished.total.finishedMinutes, 190);
      expect(finished.subjects[(lesson.name, lesson.teacher)]!.remaining, 3);
      expect(finished.lastDate, DateTime(2026, 9, 28));
      expect(finished.untilLast, 21);
    });
    test('连堂只给出首段时间时不猜最后下课时间和总时长', () {
      final s = stats(
        data(
          [
            lesson.copyWith(
              weeks: [1],
              sections: [1, 2, 3, 4],
              timeRange: '08:00-09:40',
            ),
          ],
          periods: [slots.first, ScheduleSlot.fallback[1]],
        ),
        DateTime(2026, 9, 7, 10),
      );
      expect(s.early, 1);
      expect(s.total.remaining, 1);
      expect(s.total.unknownDuration, 1);
      expect(s.total.minutes, 0);
      expect(s.unknownToday, 1);
    });
    test('按有效合并课表统计本地添加、隐藏、单次调课和停课', () {
      final table = data([
        lesson,
        lesson.copyWith(name: '隐藏'),
        lesson.copyWith(name: '物理（停课）'),
      ]);
      var edits = const ScheduleEdits();
      final series = edits.series(table).values.toList();
      edits = edits
          .hide(series[1].editId)
          .move(series.first, 1, series.first.copyWith(weeks: [4], day: 2))
          .add(lesson.copyWith(name: '活动', weeks: [1], day: 3));
      final s = stats(edits.apply(table), DateTime(2026, 9, 7, 20));
      expect(s.total.sessions, 5);
      expect(s.thisWeek.sessions, 1);
      expect(s.total.finished, 0);
      expect(s.byWeek.last.sessions, 2);
      expect(s.subjects.keys.map((k) => k.$1), unorderedEquals(['离散数学', '活动']));
    });
    test('本月早八晚课边界、未知时间、最忙日期及连续无课', () {
      final one = lesson.copyWith(weeks: [1]);
      final table = data([
        one.copyWith(timeRange: '08:59-09:50'),
        one.copyWith(name: '课二', timeRange: '09:00-10:10'),
        one.copyWith(name: '课三', timeRange: '18:00-20:00'),
        one.copyWith(name: '课四', timeRange: '错误时间'),
        one.copyWith(weeks: [5], timeRange: '08:00-09:00'),
      ], periods: ScheduleSlot.fallback);
      final s = stats(table, DateTime(2026, 9, 7, 22));
      expect(s.early, 1);
      expect(s.evening, 1);
      expect(s.monthUnknown, 1);
      expect(s.unknownToday, 1);
      expect(s.total.remaining, 2);
      expect(s.total.unknownDuration, 1);
      expect(s.busiestDate, start);
      expect(s.busiestCount, 4);
      expect(s.longestBreak, 27);
      expect(s.breakStart, DateTime(2026, 9, 8));
      expect(s.breakEnd, DateTime(2026, 10, 4));
      expect(stats(table, DateTime(2026, 9, 8)).total.remaining, 1);
    });
    test('校历优先，周末截止、开学前、结束后及估算兜底', () {
      final term = (start: start, end: DateTime(2027, 1, 15), weeks: 19);
      final table = data([
        lesson.copyWith(weeks: []),
        lesson.copyWith(day: 7, weeks: []),
      ]);
      final s = stats(table, DateTime(2026, 12, 14), official: term);
      expect(s.estimated, false);
      expect(s.currentWeek, 15);
      expect(s.untilEnd, 32);
      expect(s.total.sessions, 37);
      expect(s.byWeek, hasLength(19));
      expect(s.progress, closeTo(98 / 131, 0.001));
      final before = stats(table, DateTime(2026, 9, 6), official: term);
      expect(before.progress, 0);
      expect(before.currentWeek, isNull);
      expect(before.thisWeek.sessions, 0);
      final after = stats(table, DateTime(2027, 1, 16), official: term);
      expect(after.progress, 1);
      expect(after.currentWeek, isNull);
      expect(after.total.remaining, 0);
      expect(stats(table, start).estimated, true);
      expect(stats(data([]), start).lastDate, isNull);
    });
  });
}
