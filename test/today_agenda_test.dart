import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/schedule/today_agenda.dart';

void main() {
  final start = DateTime(2026, 12, 7);
  Course lesson(String range, {int day = 1, List<int> weeks = const [1]}) =>
      Course(
        name: range,
        sections: const [1, 2],
        weeks: weeks,
        day: day,
        timeRange: range,
      );
  TodayAgenda agenda(DateTime now, List<Course> courses) => TodayAgenda(
    schedule: ScheduleData(
      semester: '2026-2027-1',
      timeModeId: 'test',
      weekdays: ScheduleData.weekdayNames,
      slots: const [],
      courses: courses,
      notes: const [],
      fetchedAt: start,
    ),
    semesterStart: start,
    now: now,
  );

  test('start is inclusive, end exclusive and partial minutes round up', () {
    final courses = [lesson(' 8:00 - 09:40 '), lesson('10:00-11:40')];
    TodayAgenda at(int hour, int minute) =>
        agenda(DateTime(2026, 12, 7, hour, minute, 59, 999), courses);
    final before = at(7, 59).focus!;
    expect(before.status, LessonStatus.upcoming);
    expect(before.minutesLeft, 1);
    expect(before.progress, isNull);
    final active = at(8, 0).focus!;
    expect(active.status, LessonStatus.active);
    expect(active.minutesLeft, 100);
    expect(active.progress, 0);
    expect(at(8, 50).focus!.progress, .5);
    expect(at(9, 39).focus!.minutesLeft, 1);
    final gap = at(9, 40);
    expect(gap.today.first.status, LessonStatus.ended);
    expect(gap.focus!.minutesLeft, 20);
    expect(gap.focus!.course, courses.last);
    expect(at(11, 40).focus, isNull);
    expect(at(11, 40).finished, isTrue);
  });

  test('overlaps focus the closest end before any future start', () {
    final courses = [
      lesson('11:00-12:00'),
      lesson('08:00-11:00'),
      lesson('09:00-10:00'),
    ];
    expect(
      agenda(DateTime(2026, 12, 7, 9), courses).focus!.course,
      courses.last,
    );
    expect(
      agenda(DateTime(2026, 12, 7, 10), courses).focus!.course,
      courses[1],
    );
    expect(
      agenda(DateTime(2026, 12, 7, 11), courses).focus!.course,
      courses.first,
    );
  });

  test('missing and invalid ranges stay visible without inventing an end', () {
    final ranges = [
      '',
      '08:00-',
      '-09:40',
      '08:75-09:00',
      '18:00-24:00',
      '11:00-09:00',
      '07:50-07:50',
    ];
    final result = agenda(DateTime(2026, 12, 7, 23), [
      for (final range in ranges) lesson(range),
      lesson('12:00-13:00'),
    ]);
    expect(
      result.today.where((e) => e.status == LessonStatus.unknown),
      hasLength(ranges.length),
    );
    expect(
      result.today.every((e) => e.minutesLeft == null && e.progress == null),
      isTrue,
    );
    expect(result.finished, isFalse);
    expect(result.focus, isNull);
  });

  test(
    'tomorrow moves to Monday of the next week and early means before 09:00',
    () {
      final now = DateTime(2026, 12, 13, 22);
      TodayAgenda monday(List<String> times) => agenda(now, [
        lesson('07:00-07:40'),
        for (final range in times) lesson(range, weeks: [2]),
      ]);
      final early = monday(['09:00-11:00', '08:59-10:00', '']);
      expect(early.week, 1);
      expect(early.tomorrowWeek, 2);
      expect(early.tomorrow, hasLength(3));
      expect(early.earlyTomorrow, isTrue);
      expect(early.nextClassDate, DateTime(2026, 12, 14));
      expect(early.tomorrow.first.status, LessonStatus.upcoming);
      expect(early.tomorrow.first.minutesLeft, isNull);
      expect(monday(['09:00-11:00']).earlyTomorrow, isFalse);
      expect(monday(['09:00-11:00', '']).earlyTomorrow, isNull);
    },
  );

  test(
    'date search skips gaps, invalid weekdays and includes weekly classes',
    () {
      final now = DateTime(2026, 12, 12);
      final courses = [
        lesson('', day: 4, weeks: [5, 3]),
        lesson('', day: 8, weeks: [1]),
      ];
      expect(agenda(now, courses).nextClassDate, DateTime(2026, 12, 24));
      courses.add(lesson('', day: 6, weeks: []));
      expect(agenda(now, courses).nextClassDate, DateTime(2026, 12, 19));
      expect(agenda(now, []).nextClassDate, isNull);
    },
  );

  test('never repeats the first or final week outside the term', () {
    final courses = [lesson('08:00-09:40'), lesson('', day: 7, weeks: [])];
    final before = agenda(DateTime(2026, 11, 30), courses);
    expect(before.beforeTerm, isTrue);
    expect(before.week, isNull);
    expect(before.today, isEmpty);
    expect(before.nextClassDate, start);
    final eve = agenda(DateTime(2026, 12, 6), courses);
    expect(eve.today, isEmpty);
    expect(eve.tomorrowWeek, 1);
    expect(eve.tomorrow, hasLength(1));
    final last = agenda(DateTime(2026, 12, 13), courses);
    expect(last.today, hasLength(1));
    expect(last.tomorrowWeek, isNull);
    expect(last.tomorrow, isEmpty);
    expect(last.nextClassDate, isNull);
    final after = agenda(DateTime(2026, 12, 14), courses);
    expect(after.beforeTerm, isFalse);
    expect(after.week, isNull);
    expect(after.today, isEmpty);
    expect(after.nextClassDate, isNull);
  });
}
