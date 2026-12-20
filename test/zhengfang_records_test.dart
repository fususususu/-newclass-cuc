import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/schedule/zhengfang_records.dart';

void main() {
  test('成绩页按表头解析', () {
    const html = '''
<table><tr><td>学年</td><td>学期</td><td>课程名称</td><td>课程性质</td>
<td>学分</td><td>绩点</td><td>成绩</td></tr>
<tr><td>2026-2027</td><td>1</td><td>高等数学</td><td>必修</td>
<td>4.0</td><td>3.7</td><td>88</td></tr></table>''';
    final grades = ZhengfangRecords.parseGrades(html);
    expect(grades, hasLength(1));
    expect(grades.single.courseName, '高等数学');
    expect(grades.single.score, '88');
    expect(grades.single.credit, '4.0');
  });

  test('考试页按表头解析', () {
    const html = '''
<table><tr><td>课程名称</td><td>考试时间</td><td>考试地点</td><td>座位号</td></tr>
<tr><td>大学英语</td><td>2027年1月10日(09:00-11:00)</td>
<td>河西A1-401</td><td>12</td></tr></table>''';
    final exams = ZhengfangRecords.parseExams(html);
    expect(exams, hasLength(1));
    expect(exams.single.place, '河西A1-401');
    expect(exams.single.seat, '12');
  });

  test('无表头时返回空，不抛错', () {
    expect(ZhengfangRecords.parseGrades('<html>登录</html>'), isEmpty);
    expect(ZhengfangRecords.parseExams(''), isEmpty);
  });
}
