import 'dart:convert';
import 'dart:js_interop';

import 'package:newclass/core/schedule/schedule_parser.dart';
import 'package:newclass/core/schedule/web_rows.dart';
import 'package:newclass/core/models/schedule_data.dart';

@JS('parseCampus')
external set parseCampus(JSFunction value);

String extract(String source, String date) {
  if (source.length > 100000) throw const FormatException('内容太长，请只复制个人课表');
  final text = source
      .replaceAll('\r', '')
      .replaceAll(RegExp('[\\u200b\\ufeff]'), '')
      .replaceAllMapped(
        RegExp('[０-９]'),
        (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 65248),
      )
      .replaceAll('，', ',')
      .replaceAll('－', '-');
  if (RegExp(r'连上\s*\d{3,}|[-至~]\s*\d{5,}|(?:密码|验证码|__VIEWSTATE)')
      .hasMatch(text)) {
    throw const FormatException('请只粘贴课表表格，不要粘贴登录信息');
  }
  final heading = RegExp(r'(\d{4})\s*[-—]\s*(\d{4})\s*学年\s*第\s*([12一二])\s*学期')
      .firstMatch(text);
  final label = heading == null
      ? ''
      : '${heading[1]}-${heading[2]}学年第${heading[3]}学期';
  final cells = StringBuffer(), changes = StringBuffer();
  bool inChanges = false;
  for (final line in text.split('\n')) {
    if (line.contains('原上课') || line.contains('现上课')) inChanges = true;
    if (inChanges) {
      final fields = line.split('\t');
      if (fields.length >= 4) {
        changes.write(
          '<tr>${fields.map((v) => '<td>${htmlEscape.convert(v)}</td>').join()}</tr>',
        );
      }
    } else {
      for (final field in line.split('\t')) {
        final v = field.trim();
        if (v.isEmpty) continue;
        if (RegExp(r'^(?:上午|下午|晚上|早晨|时间|第\s*\d+\s*节|星期[一二三四五六日])$')
            .hasMatch(v)) {
          cells.write('</td><td>');
          continue;
        }
        cells.write('${htmlEscape.convert(v)}<br>');
      }
    }
  }
  final data = ScheduleParser.parse(
    '$label<table id="Table1"><tr><td>$cells</td></tr></table><table>$changes</table>',
  );
  final start = date.isEmpty
      ? SemesterCalendar.defaultStart(data.semester)
      : DateTime.parse(date);
  if (start.weekday != 1) throw const FormatException('请选择第一周的星期一');
  if (data.courses.any(
    (c) =>
        c.weeks.isEmpty ||
        c.weeks.any((w) => w < 1 || w > 60) ||
        c.sections.isEmpty ||
        c.sections.any((n) => n < 1 || n > 12) ||
        c.name == '未命名课程',
  )) {
    throw const FormatException('课程名、节次或周次不完整，请重新复制完整表格');
  }
  final rows = webRows(data, start);
  rows.sort(
    (a, b) => (a['date']! + a['time']!.padLeft(11, '0')).compareTo(
      b['date']! + b['time']!.padLeft(11, '0'),
    ),
  );
  return jsonEncode({
    'rows': rows,
    'semester': data.semester,
    'start': start.toIso8601String().substring(0, 10),
    'review': text.contains('调') || text.contains('补') || text.contains('停'),
  });
}

void main() {
  parseCampus = ((JSString source, JSString date) {
    try {
      return extract(source.toDart, date.toDart).toJS;
    } on FormatException catch (e) {
      return jsonEncode({'error': e.message}).toJS;
    } catch (_) {
      return '{"error":"没有识别到课程，请复制包含课程名、星期、节次和周次的表格。"}'.toJS;
    }
  }).toJS;
}
