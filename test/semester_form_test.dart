import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/schedule/semester_form.dart';

void main() {
  group('academicYear', () {
    test('识别连字符、中文破折号与斜杠分隔的连续学年', () {
      expect(academicYear('2026-2027'), '2026-2027');
      expect(academicYear('2026—2027'), '2026-2027');
      expect(academicYear('2026/2027'), '2026-2027');
    });
    test('学年不连续或格式错误返回 null', () {
      expect(academicYear('2026-2028'), isNull);
      expect(academicYear('2026'), isNull);
      expect(academicYear('2026-2027-1'), '2026-2027');
    });
  });

  group('termNumber', () {
    test('识别数字、中文与“第N学期”写法', () {
      expect(termNumber('1'), '1');
      expect(termNumber('2'), '2');
      expect(termNumber('一'), '1');
      expect(termNumber('二'), '2');
      expect(termNumber('第1学期'), '1');
      expect(termNumber('第 2 学期'), '2');
    });
    test('无法识别返回 null', () {
      expect(termNumber('春季'), isNull);
      expect(termNumber('上学期'), isNull);
    });
  });

  group('validSemester / adjacentSemester', () {
    test('仅接受 学年-学年-学期 格式', () {
      expect(validSemester('2026-2027-1'), isTrue);
      expect(validSemester('2026-2027-2'), isTrue);
      expect(validSemester('2026-2027-3'), isFalse);
      expect(validSemester('2026-2028-1'), isFalse);
      expect(validSemester('2026-2027'), isFalse);
    });
    test('相邻学期换算', () {
      expect(adjacentSemester('2026-2027-1', 1), '2026-2027-2');
      expect(adjacentSemester('2026-2027-2', 1), '2027-2028-1');
      expect(adjacentSemester('2026-2027-1', -1), '2025-2026-2');
      expect(adjacentSemester('2026-2027-2', -1), '2026-2027-1');
    });
  });

  group('SemesterForm', () {
    const html = '''
<html><body>
<div>2026-2027学年第1学期学生个人课程表</div>
<input type="hidden" name="__VIEWSTATE" value="vs1"/>
<select name="ctl00\$ddlXND">
  <option value="2025-2026">2025-2026</option>
  <option value="2026-2027" selected="selected">2026-2027</option>
  <option value="2027-2028">2027-2028</option>
</select>
<select name="ctl00\$ddlXQ">
  <option value="1">第1学期</option>
  <option value="2">第2学期</option>
</select>
</body></html>
''';

    test('从下拉框读取当前学期，并与标题一致时通过', () {
      final form = SemesterForm.parse(html);
      expect(form.selected, '2026-2027-1');
      expect(form.semester, '2026-2027-1');
    });

    test('标题与下拉框所选学期不一致时抛错', () {
      final form = SemesterForm.parse(html.replaceFirst(
        '2026-2027学年第1学期',
        '2026-2027学年第2学期',
      ));
      expect(form.selected, '2026-2027-1');
      expect(() => form.semester, throwsFormatException);
    });

    test('无下拉框时退回标题识别', () {
      final form = SemesterForm.parse(
        '<html><body><div>2026-2027学年第2学期学生个人课程表</div></body></html>',
      );
      expect(form.selected, isNull);
      expect(form.semester, '2026-2027-2');
    });

    test('change 生成切到目标学期的回发字段', () {
      final form = SemesterForm.parse(html);
      final fields = form.change('2026-2027-2');
      expect(fields['__VIEWSTATE'], 'vs1');
      expect(fields['ctl00\$ddlXND'], '2026-2027');
      expect(fields['ctl00\$ddlXQ'], '2');
      expect(fields['__EVENTTARGET'], 'ctl00\$ddlXQ');
    });

    test('跨学年切换时先提交学年', () {
      final form = SemesterForm.parse(html);
      final fields = form.change('2027-2028-1');
      expect(fields['ctl00\$ddlXND'], '2027-2028');
      expect(fields['__EVENTTARGET'], 'ctl00\$ddlXND');
      // 学年回发时学期保留当前值，下一轮回发再切学期。
      expect(fields['ctl00\$ddlXQ'], '1');
    });

    test('教务未开放的目标学期抛错', () {
      final form = SemesterForm.parse(html);
      expect(() => form.change('2028-2029-1'), throwsFormatException);
    });
  });
}
