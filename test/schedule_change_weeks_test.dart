import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/schedule/schedule_parser.dart';

// 调停补课周次拆分：标记只出现在受影响周，带提前/推迟方向与原/现溯源。
// 开学日 2026-08-31（周一）为第 1 周：第17周周四 = 12月24日。
String _page({required String cell, required String changes}) =>
    '''
<html><body>
<div>2026-2027学年第1学期学生个人课程表</div>
<table id="Table1">
  <tr><td>时间</td><td>星期一</td><td>星期二</td><td>星期三</td><td>星期四</td>
      <td>星期五</td><td>星期六</td><td>星期日</td></tr>
  <tr><td>第5节</td><td></td><td></td><td></td><td>$cell</td>
      <td></td><td></td><td></td></tr>
  <tr><td>第1节</td>
      <td>高等数学<br>周一第1-2节{第1-18周}<br>林老师<br>河西A1-401</td>
      <td></td><td></td><td></td><td></td><td></td><td></td></tr>
</table>
<table>
  <tr><td>编号</td><td>课程名称</td><td>原上课时间地点教师</td>
      <td>现上课时间地点教师</td><td>申请时间</td></tr>
  $changes
</table>
</body></html>
''';

const _historyCell =
    '中国近现代史纲要<br>周四第5-6节{第1-18周}<br>张老师<br>河西A1-403<br>'
    '<font color="red">（停341A）</font>';

void main() {
  test('停课待补：只有受影响周标停课，其他周与正常课无标记', () {
    final data = ScheduleParser.parse(
      _page(
        cell: _historyCell,
        changes:
            '<tr><td>停341A</td><td>中国近现代史纲要</td>'
            '<td>周4第5节连上2节{第17-17周}/河西A1-403/张老师</td>'
            '<td>无</td><td>2026-12-20 10:00</td></tr>',
      ),
    );

    // 第16/18周史纲正常上课，无停课误标。
    for (final week in [1, 16, 18]) {
      final history = data.coursesFor(week: week, day: 4).single;
      expect(history.name, contains('史纲要'));
      expect(history.flag, '', reason: '第$week周不应有标记');
    }
    final cancelled = data.coursesFor(week: 17, day: 4).single;
    expect(cancelled.flag, '停·原周四第5-6节·待补');
    expect(cancelled.note, contains('原定 第17周 周四 第5-6节（12月24日）'));
    expect(cancelled.note, contains('河西A1-403 张老师'));
    expect(cancelled.note, contains('尚未安排补课（待补）'));
    // 无关的正常课从不带标记。
    expect(data.courses.where((c) => c.name == '高等数学').single.flag, '');
    expect(data.notes.single, contains('停341A'));
  });

  test('停课已安排补课：补课课程只在补课周出现并溯源原周', () {
    final data = ScheduleParser.parse(
      _page(
        cell: _historyCell,
        changes:
            '<tr><td>停341A</td><td>中国近现代史纲要</td>'
            '<td>周4第5节连上2节{第17-17周}/河西A1-403/张老师</td>'
            '<td>周6第5节连上2节{第17-17周}/河西B2-101/张老师</td>'
            '<td>2026-12-20 10:00</td></tr>',
      ),
    );

    expect(
      data.coursesFor(week: 17, day: 4).single.flag,
      '停·原周四第5-6节→补到周六第5-6节',
    );
    final makeup = data.coursesFor(week: 17, day: 6).single;
    expect(makeup.flag, '补·原周四第5-6节补到周六第5-6节');
    expect(makeup.room, '河西B2-101');
    expect(makeup.note, contains('已安排补课 第17周 周六 第5-6节'));
    expect(makeup.note, contains('推迟'));
    // 补课不出现在其他周的周六。
    expect(data.coursesFor(week: 16, day: 6), isEmpty);
    expect(data.coursesFor(week: 18, day: 6), isEmpty);
  });

  test('调课推迟：原周标调至哪天，现时间生成调·原周课程', () {
    final data = ScheduleParser.parse(
      _page(
        cell:
            '中国近现代史纲要<br>周四第5-6节{第1-18周}<br>张老师<br>河西A1-403<br>'
            '<font color="red">（调208A）</font>',
        changes:
            '<tr><td>调208A</td><td>中国近现代史纲要</td>'
            '<td>周4第5节连上2节{第10-10周}/河西A1-403/张老师</td>'
            '<td>周5第7节连上2节{第10-10周}/河西B1-203/张老师</td>'
            '<td>2026-11-01 09:00</td></tr>',
      ),
    );

    final original = data.coursesFor(week: 10, day: 4).single;
    expect(original.flag, '调·推迟至周五第7-8节');
    expect(original.note, contains('调课（调208A）：原 第10周 周四 第5-6节'));
    expect(original.note, contains('现 第10周 周五 第7-8节'));
    expect(original.note, contains('河西B1-203'));
    expect(original.note, contains('（推迟）'));

    final moved = data.coursesFor(week: 10, day: 5).single;
    expect(moved.flag, '调·原周四第5-6节');
    expect(moved.sections, [7, 8]);
    expect(moved.room, '河西B1-203');
    // 其他周周四正常无标记，周五无多余课程。
    expect(data.coursesFor(week: 9, day: 4).single.flag, '');
    expect(data.coursesFor(week: 11, day: 4).single.flag, '');
    expect(data.coursesFor(week: 9, day: 5), isEmpty);
    expect(data.coursesFor(week: 11, day: 5), isEmpty);
  });

  test('调课提前：原周标提前至周三，生成课程溯源原周四', () {
    final data = ScheduleParser.parse(
      _page(
        cell:
            '中国近现代史纲要<br>周四第5-6节{第1-18周}<br>张老师<br>河西A1-403<br>'
            '<font color="red">（调209A）</font>',
        changes:
            '<tr><td>调209A</td><td>中国近现代史纲要</td>'
            '<td>第10周周四第5-6节/河西A1-403/张老师</td>'
            '<td>第10周周三第5-6节/河西A1-403/张老师</td>'
            '<td>2026-11-01 09:00</td></tr>',
      ),
    );

    expect(data.coursesFor(week: 10, day: 4).single.flag, '调·提前至周三第5-6节');
    final moved = data.coursesFor(week: 10, day: 3).single;
    expect(moved.flag, '调·原周四第5-6节');
    expect(moved.note, contains('（提前）'));
    expect(data.coursesFor(week: 9, day: 3), isEmpty);
  });

  test('补课溯源：原时间写日期时换算周次，只在目标周出现', () {
    final data = ScheduleParser.parse(
      _page(
        cell: '中国近现代史纲要<br>周四第5-6节{第1-18周}<br>张老师<br>河西A1-403',
        changes:
            '<tr><td>补512A</td><td>中国近现代史纲要</td>'
            '<td>2026年12月24日 周四第5-6节/河西A1-403/张老师</td>'
            '<td>周6第5节连上2节{第18-18周}/河西B2-101/张老师</td>'
            '<td>2026-12-25 09:00</td></tr>',
      ),
    );

    final makeup = data.coursesFor(week: 18, day: 6).single;
    expect(makeup.flag, '补·原第17周周四第5-6节补到周六第5-6节');
    // 12月24日 = 第17周周四，备注同时给出周次与日期。
    expect(makeup.note, contains('补 第17周 周四 第5-6节（12月24日）'));
    expect(makeup.note, contains('现 第18周 周六 第5-6节'));
    expect(makeup.note, contains('推迟补课'));
    expect(data.coursesFor(week: 17, day: 6), isEmpty);
    // 补课记录不改动原周课程（无停课记录时第17周周四保持正常）。
    expect(data.coursesFor(week: 17, day: 4).single.flag, '');
  });

  test('停课原时间写日期时按开学日换算到正确周', () {
    final data = ScheduleParser.parse(
      _page(
        cell: _historyCell,
        changes:
            '<tr><td>停341A</td><td>中国近现代史纲要</td>'
            '<td>2026-12-24 周四第5-6节/河西A1-403/张老师</td>'
            '<td>待定</td><td>2026-12-20 10:00</td></tr>',
      ),
    );

    expect(data.coursesFor(week: 17, day: 4).single.flag, '停·原周四第5-6节·待补');
    expect(data.coursesFor(week: 16, day: 4).single.flag, '');
    expect(
      data.coursesFor(week: 17, day: 4).single.note,
      contains('尚未安排补课（待补）'),
    );
  });

  test('无法解析周次或匹配不到课程：网格不挂标记，只进 notes', () {
    final data = ScheduleParser.parse(
      _page(
        cell: _historyCell,
        changes:
            '<tr><td>停341A</td><td>中国近现代史纲要</td>'
            '<td>待定</td><td>待定</td><td>2026-12-20 10:00</td></tr>'
            '<tr><td>调999A</td><td>不存在的课程</td>'
            '<td>周2第1节连上2节{第5-5周}/河西A1-101/王老师</td>'
            '<td>周3第1节连上2节{第5-5周}/河西A1-102/王老师</td>'
            '<td>2026-10-01 09:00</td></tr>',
      ),
    );

    // 每一周史纲都正常显示，无停课误标；编号保留在备注。
    for (final week in [1, 10, 17, 18]) {
      expect(data.coursesFor(week: week, day: 4).single.flag, '');
    }
    final history = data.courses.firstWhere((c) => c.name.contains('史纲要'));
    expect(history.note, contains('停341A'));
    expect(history.note, contains('未确认受影响周次'));
    // 匹配不到的调课不生成课程，两条记录都在 notes 列表里。
    expect(data.courses.where((c) => c.name == '不存在的课程'), isEmpty);
    expect(data.notes.length, 2);
    expect(data.notes.join('\n'), contains('停341A'));
    expect(data.notes.join('\n'), contains('调999A'));
  });
}
