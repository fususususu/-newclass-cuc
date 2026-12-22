import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/schedule/schedule_parser.dart';

// 贴近协和老正方真实结构的合成样本（非真实个人数据）：
// 外层布局表套主表、早晨行、rowspan 合并、逗号节次、叠课、调停课表。
const _html = '''
<html><body>
<div>2026-2027学年第一学期学生个人课程表</div>
<table><tr><td>
<table id="Table1">
  <tr><td>时间</td><td>星期一</td><td>星期二</td><td>星期三</td><td>星期四</td>
      <td>星期五</td><td>星期六</td><td>星期日</td></tr>
  <tr><td>早晨</td><td></td><td></td><td></td><td></td><td></td><td></td><td></td></tr>
  <tr><td>第1节</td>
    <td rowspan="2">高等数学<br>周一第1,2节{第1-18周}<br>林老师<br>河西A1-401</td>
    <td rowspan="2">大学英语<br>星期二第1、2节{第1-16周|单周}<br>杜老师<br>河西B3-302</td>
    <td rowspan="2">体育<br>周三第1节连上2节{第1-18周}<br>西区田径场<br>王老师</td>
    <td></td><td></td><td></td><td></td></tr>
  <tr><td>第2节</td><td></td><td></td><td></td><td></td></tr>
  <tr><td>第5节</td><td></td><td></td><td></td>
    <td rowspan="2">中国近现代史纲要<br>周四第5,6节{第1-18周}<br>张老师<br>河西A1-403<br>
      <font color="red">（停341A）</font></td>
    <td rowspan="2">程序设计<br>周五第5-6节第2-17周<br>机房七</td>
    <td></td><td></td></tr>
  <tr><td>第9节</td>
    <td>选修课A<br>周一第9,10节{第1-8周}<br>李老师<br>河西A3-101<br>
        选修课B<br>周一第9,10节{第9-18周|双周}<br>赵老师<br>河西A3-102</td>
    <td></td><td></td><td></td><td></td><td></td><td></td></tr>
</table>
</td></tr></table>
<table>
  <tr><td>编号</td><td>课程名称</td><td>原上课时间地点教师</td>
      <td>现上课时间地点教师</td><td>申请时间</td></tr>
  <tr><td>停341A</td><td>中国近现代史纲要</td>
      <td>周4第5节连上2节{第17-17周}/河西A1-403/张老师</td>
      <td>周4第5节连上2节{第18-18周}/河西A1-403/张老师</td>
      <td>2026-12-20 10:00</td></tr>
</table>
</body></html>
''';

void main() {
  test('真实结构：完整一周、逗号节次、叠课、第17周不丢课', () {
    final data = ScheduleParser.parse(_html);
    expect(data.semester, '2026-2027-1');
    // 高数/英语/体育/史纲(正常周+第17周停课拆分)/程序设计/选修A/选修B，
    // 调停课表不冒充课程；停341A 补课时间与第18周正常史纲重合，不重复生成。
    expect(data.courses.length, 8);
    expect(data.notes.length, 1);
    expect(data.notes.single, contains('停341A'));

    final math = data.courses.firstWhere((c) => c.name == '高等数学');
    expect(math.day, 1);
    expect(math.sections, [1, 2]);
    expect(math.weeks.first, 1);
    expect(math.weeks.last, 18);
    expect(math.room, '河西A1-401');
    expect(math.teacher, '林老师');

    final english = data.courses.firstWhere((c) => c.name == '大学英语');
    expect(english.sections, [1, 2]);
    expect(english.weeks.every((w) => w.isOdd), isTrue);
    expect(english.weeks.last, 15);

    final pe = data.courses.firstWhere((c) => c.name == '体育');
    expect(pe.sections, [1, 2]);
    expect(pe.room, '西区田径场');
    expect(pe.teacher, '王老师');

    // 史纲正常周无标记（不能每一周都显示停课），只有第17周标停课。
    final history = data.courses.firstWhere(
      (c) => c.name.contains('史纲要') && c.flag.isEmpty,
    );
    expect(history.day, 4);
    expect(history.sections, [5, 6]);
    expect(history.weeks, containsAll([1, 16, 18]));
    expect(history.weeks, isNot(contains(17)));
    final cancelled = data.courses.firstWhere(
      (c) => c.name.contains('史纲要') && c.flag.startsWith('停'),
    );
    expect(cancelled.weeks, [17]);
    expect(cancelled.note, contains('停课（停341A）'));
    expect(cancelled.note, contains('原定 第17周 周四 第5-6节'));
    expect(cancelled.note, contains('已安排补课 第18周 周四 第5-6节'));
    expect(cancelled.note, contains('推迟'));
    // 第16/18周史纲正常上课、无停课标记；第17周只有停课状态。
    expect(data.coursesFor(week: 16, day: 4).single.flag, '');
    expect(
      data.coursesFor(week: 17, day: 4).single.flag,
      '停·原周四第5-6节→补到第18周周四第5-6节',
    );
    expect(data.coursesFor(week: 18, day: 4).single.flag, '');

    final coding = data.courses.firstWhere((c) => c.name == '程序设计');
    expect(coding.room, '机房七');
    expect(coding.weeks.last, 17);

    // 叠课两门都在，互不吞没。
    expect(data.courses.where((c) => c.name.startsWith('选修课')).length, 2);

    // 第17周：高数/体育/史纲/程序设计都在，不能只剩调停课那门。
    final week17 = data.coursesFor(week: 17).map((c) => c.name).toSet();
    expect(week17, containsAll(['高等数学', '体育', '中国近现代史纲要', '程序设计']));
    // 任意周切换都能看到该周完整课表。
    expect(data.coursesFor(week: 1).length, greaterThanOrEqualTo(4));
    expect(data.coursesFor(week: 18).map((c) => c.name), contains('高等数学'));
  });

  test('只有调停课表没有主课表时报错，不保存空课表', () {
    const html = '''
    <html><body><table>
      <tr><td>编号</td><td>课程名称</td><td>原上课时间地点教师</td>
          <td>现上课时间地点教师</td><td>申请时间</td></tr>
      <tr><td>停341A</td><td>中国近现代史纲要</td><td>周4第5节</td>
          <td>周4第5节</td><td>2026-12-20</td></tr>
    </table></body></html>''';
    expect(
      () => ScheduleParser.parse(html),
      throwsA(isA<ScheduleParseException>()),
    );
  });
}
