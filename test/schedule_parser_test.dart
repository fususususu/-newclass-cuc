import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/schedule/schedule_parser.dart';

const _html = r'''
<html><body>
<div>2026-2027学年第1学期学生个人课程表</div>
<table id="Table1">
<tr><td>星期一</td><td>星期二</td></tr>
<tr><td>高等数学A(1)<br>周一第1-2节{第6-8周}<br>张三<br>2213</td>
<td>C程序设计<br>周二第1-2节{第7周}<br>李四<br>4305</td></tr>
<tr><td>课程A<br>周一第3-4节{第1-4周|单周}<br>王五<br>A101<br>
课程B<br>周一第3-4节{第1-4周|双周}<br>赵六<br>B202</td></tr>
</table>
</body></html>
''';

void main() {
  test('parses the timetable HTML structure', () {
    final data = ScheduleParser.parse(
      _html,
      fetchedAt: DateTime(2026, 11, 25, 18, 12),
    );

    expect(data.semester, '2026-2027-1');
    expect(data.timeModeId, 'cuc');
    expect(data.currentWeekHint, isNull);
    expect(data.weekdays.length, 7);
    expect(data.weekdays.first, '星期一');
    expect(data.fetchedAt, DateTime(2026, 11, 25, 18, 12));

    expect(data.slots.length, 6);
    expect(data.slots.first.label, '1,2节');
    expect(data.slots.first.sections, [1, 2]);
    expect(data.slots.first.timeRange, '8:20-10:00');

    expect(data.courses.length, 4);
    final math = data.courses.firstWhere((c) => c.name == '高等数学A(1)');
    expect(math.day, 1);
    expect(math.teacher, '张三');
    expect(math.room, '2213');
    expect(math.sections, [1, 2]);
    expect(math.weeks, [6, 7, 8]);
    expect(math.flag, '');
    expect(math.rawWeeks, '{第6-8周}');
    expect(math.rawPeriod, '第1-2节');

    final c = data.courses.firstWhere((c) => c.name == 'C程序设计');
    expect(c.day, 2);
    expect(c.flag, isEmpty);
    expect(c.weeks, [7]);

    final courseA = data.courses.firstWhere((c) => c.name == '课程A');
    expect(courseA.weeks, [1, 3]);
    expect(courseA.sections, [3, 4]);

    final courseB = data.courses.firstWhere((c) => c.name == '课程B');
    expect(courseB.weeks, [2, 4]);

    expect(data.notes, isEmpty);
    expect(
      data.coursesFor(week: 7, day: 1).map((c) => c.name),
      contains('高等数学A(1)'),
    );
    expect(
      data.coursesFor(week: 9, day: 1).map((c) => c.name),
      isNot(contains('高等数学A(1)')),
    );
  });

  test('throws when the timetable table is missing', () {
    expect(
      () => ScheduleParser.parse('<html><body>login</body></html>'),
      throwsA(isA<ScheduleParseException>()),
    );
  });

  test('default semester start matches the current term', () {
    expect(SemesterCalendar.defaultStart('2026-2027-1'), DateTime(2026, 8, 31));
    expect(SemesterCalendar.defaultStart('2026-2027-2'), DateTime(2027, 2, 22));
    expect(
      SemesterCalendar.weekForDate(
        DateTime(2026, 11, 25),
        DateTime(2026, 8, 31),
      ),
      13,
    );
  });
}
