import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/data/schedule_api.dart';
import 'package:newclass/core/schedule/schedule_parser.dart';

// 按协和学院老正方课表结构构造的合成样本（非真实个人数据）。
const _html = '''
<html><body>
<div>2026-2027学年第1学期学生个人课程表</div>
<table id="Table1">
  <tr>
    <td>时间</td><td>星期一</td><td>星期二</td><td>星期三</td><td>星期四</td>
    <td>星期五</td><td>星期六</td><td>星期日</td>
  </tr>
  <tr>
    <td>第1节</td><td></td><td></td>
    <td>高等数学III(A)<br>周三第1-2节{第2-2周|双周}<br>林老师<br>河西A1-401<br>
      <font color="red">（调112A）、（调116A）</font><br>
      高等数学III(A)<br>周三第1-2节{第3-17周}<br>林老师<br>河西A1-401</td>
    <td></td>
    <td>大学英语（一级）<br>周五第7-8节{第3-3周|单周}<br>杜老师<br>河西B3-302<br>
      <font color="red">（停900A）</font></td>
    <td></td><td></td>
  </tr>
  <tr>
    <td>第3节</td>
    <td>管理学<br>周一第3-4节{第1-16周}<br>陈老师<br>河西A1-202</td>
    <td></td><td></td><td></td><td></td><td></td><td></td>
  </tr>
</table>
<table>
  <tr><td>编号</td><td>课程名称</td><td>原上课时间地点教师</td>
      <td>现上课时间地点教师</td><td>申请时间</td></tr>
  <tr><td>补405A</td><td>高等数学III(A)</td>
      <td>周5第1节连上2节{第8-8周双周}/河西A3-303/林老师</td>
      <td>周4第5节连上2节{第12-12周双周}/河西B1-203/林老师</td>
      <td>2026-10-23 06:59</td></tr>
</table>
</body></html>
''';

void main() {
  test('parses Zhengfang timetable with parity, stacking and changes', () {
    final data = ScheduleParser.parse(
      _html,
      fetchedAt: DateTime(2026, 12, 21, 1, 35),
    );

    expect(data.semester, '2026-2027-1');
    expect(data.weekdays.length, 7);
    expect(data.slots.length, 6);
    expect(data.slots.first.sections, [1, 2]);
    expect(data.weekCount, 17);

    // 同一单元格叠两门高等数学 + 英语 + 管理学 + 补405A 生成的补课。
    expect(data.courses.length, 5);

    final evenOnly = data.courses.firstWhere(
      (c) => c.name == '高等数学III(A)' && c.weeks.length == 1,
    );
    expect(evenOnly.day, 3);
    expect(evenOnly.sections, [1, 2]);
    expect(evenOnly.weeks, [2]);
    expect(evenOnly.teacher, '林老师');
    expect(evenOnly.room, '河西A1-401');
    // 页底表无调112A/调116A 记录，周次无法确认：网格不挂标记，
    // 编号只保留在备注里，不能误标每一周。
    expect(evenOnly.flag, '');
    expect(evenOnly.note, contains('调112A'));

    final main = data.courses.firstWhere(
      (c) => c.name == '高等数学III(A)' && c.weeks.length > 1,
    );
    expect(main.weeks.first, 3);
    expect(main.weeks.last, 17);
    expect(main.flag, '');

    final english = data.courses.firstWhere((c) => c.name.startsWith('大学英语'));
    expect(english.day, 5);
    expect(english.sections, [7, 8]);
    expect(english.weeks, [3]);
    // 无停900A 记录确认周次，不挂停课标记，编号进备注。
    expect(english.flag, '');
    expect(english.note, contains('停900A'));

    // 补405A：只在第12周周四出现，简标溯源原周五，备注含完整对比。
    final makeup = data.courses.firstWhere((c) => c.flag.startsWith('补'));
    expect(makeup.name, '高等数学III(A)');
    expect(makeup.day, 4);
    expect(makeup.sections, [5, 6]);
    expect(makeup.weeks, [12]);
    expect(makeup.room, '河西B1-203');
    expect(makeup.flag, '补·原第8周周五第1-2节补到周四第5-6节');
    expect(makeup.note, contains('补 第8周 周五 第1-2节'));
    expect(makeup.note, contains('现 第12周 周四 第5-6节'));
    expect(makeup.note, contains('推迟补课'));
    expect(data.coursesFor(week: 11, day: 4), isEmpty);
    expect(
      data.coursesFor(week: 12, day: 4).single.flag,
      '补·原第8周周五第1-2节补到周四第5-6节',
    );

    expect(data.coursesFor(week: 2, day: 3).length, 1);
    expect(data.coursesFor(week: 3, day: 3).length, 1);
    expect(data.coursesFor(week: 3, day: 5).length, 1);
    expect(data.coursesFor(week: 4, day: 5), isEmpty);

    expect(data.notes.length, 1);
    expect(data.notes.single, contains('补405A'));
    expect(data.notes.single, contains('河西B1-203'));
  });

  test('throws when the timetable table is missing', () {
    expect(
      () => ScheduleParser.parse('<html><body>用户登录</body></html>'),
      throwsA(isA<ScheduleParseException>()),
    );
  });

  test('后台 isolate 解码解析与主线程结果一致', () async {
    final bytes = Uint8List.fromList(utf8.encode(_html));
    final direct = ScheduleParser.parse(_html);
    final viaIsolate = await Isolate.run(
      () => decodeAndParseSchedule(bytes, 200, false),
    );
    expect(viaIsolate.semester, direct.semester);
    expect(viaIsolate.weekCount, direct.weekCount);
    expect(viaIsolate.notes, direct.notes);
    expect(
      viaIsolate.courses.map((c) => (c.name, c.day, c.flag, c.weeks.length)),
      direct.courses.map((c) => (c.name, c.day, c.flag, c.weeks.length)),
    );
  });
}
