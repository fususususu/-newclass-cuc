import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../models/course.dart';
import '../models/schedule_data.dart';

class ScheduleParseException implements Exception {
  const ScheduleParseException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 福建师范大学协和学院老正方教务个人课表（xskbcx.aspx）解析。
///
/// 课程块（单元格内以 <br> 分行，同一时段可叠多门不同周次的课）：
///   课程名
///   周X第N-M节{第a-b周|单周/双周}
///   教师
///   教室
///   （调112A）、（停900A）   ← 红色调停课编号，可缺省
/// 页底另有调、停（补）课信息表，合并进 [ScheduleData.notes]，
/// 编号同时写入对应课程的 [Course.flag]。
class ScheduleParser {
  const ScheduleParser._();

  static final _courseLine = RegExp(
    r'周([一二三四五六日天])第(\d+)(?:-(\d+))?节'
    r'\{第(\d+)(?:-(\d+))?周(?:\|(单周|双周))?\}',
  );
  static final _changeCode = RegExp(r'[（(]([调停补])([^）)]+)[）)]');
  static const _weekdayOf = {
    '一': 1,
    '二': 2,
    '三': 3,
    '四': 4,
    '五': 5,
    '六': 6,
    '日': 7,
    '天': 7,
  };

  static ScheduleData parse(String html, {DateTime? fetchedAt}) {
    final document = html_parser.parse(html);
    final table = _timetable(document);
    if (table == null) {
      throw const ScheduleParseException('未找到课表表格');
    }

    final courses = <Course>[];
    for (final cell in table.querySelectorAll('td')) {
      courses.addAll(_parseCell(_cellLines(cell)));
    }

    final notes = _changeNotes(document);
    var weekCount = 0;
    for (final course in courses) {
      for (final week in course.weeks) {
        if (week > weekCount) weekCount = week;
      }
    }

    return ScheduleData(
      semester: _semester(document),
      // 正方课表页无时间模式概念；作息为协和学院上课时间表（2026-12-21 用户提供）：
      // 1节8:20-9:05 2节9:15-10:00 3节10:20-11:05 4节11:15-12:00
      // 5节14:00-14:45 6节14:55-15:40 7节15:50-16:35 8节16:45-17:30
      // 9节18:30-19:15 10节19:25-20:10 11节20:20-21:05 12节21:15-22:00
      timeModeId: 'cuc',
      weekdays: List<String>.from(ScheduleData.weekdayNames),
      slots: const [
        ScheduleSlot(label: '1,2节', sections: [1, 2], timeRange: '8:20-10:00'),
        ScheduleSlot(label: '3,4节', sections: [3, 4], timeRange: '10:20-12:00'),
        ScheduleSlot(label: '5,6节', sections: [5, 6], timeRange: '14:00-15:40'),
        ScheduleSlot(label: '7,8节', sections: [7, 8], timeRange: '15:50-17:30'),
        ScheduleSlot(label: '9,10节', sections: [9, 10], timeRange: '18:30-20:10'),
        ScheduleSlot(label: '11,12节', sections: [11, 12], timeRange: '20:20-22:00'),
      ],
      courses: courses,
      notes: notes,
      fetchedAt: fetchedAt ?? DateTime.now(),
      weekCount: weekCount,
    );
  }

  /// 课表主表：优先 id=Table1（老正方常见），否则取含星期表头的表。
  static dom.Element? _timetable(dom.Document document) {
    // table.text 会遍历全部后代节点，每张表只取一次，避免重复全表扫描。
    final byId = document.querySelector('table#Table1');
    if (byId != null && _courseLine.hasMatch(byId.text)) return byId;
    for (final table in document.querySelectorAll('table')) {
      final text = table.text;
      if (text.contains('星期一') && _courseLine.hasMatch(text)) {
        return table;
      }
    }
    return byId;
  }

  static List<Course> _parseCell(List<String> lines) {
    final courses = <Course>[];
    var i = 0;
    while (i < lines.length) {
      final match = _courseLine.firstMatch(lines[i]);
      if (match == null || i == 0) {
        i++;
        continue;
      }
      final periodStart = int.parse(match.group(2)!);
      final periodEnd = int.parse(match.group(3) ?? match.group(2)!);
      final weekStart = int.parse(match.group(4)!);
      final weekEnd = int.parse(match.group(5) ?? match.group(4)!);
      final parity = match.group(6);
      final weeks = [
        for (var week = weekStart; week <= weekEnd; week++)
          if (parity == null ||
              (parity == '单周' && week.isOdd) ||
              (parity == '双周' && week.isEven))
            week,
      ];

      // 其后依次为教师、教室、红色调停课编号行（顺序以实测截图为准）。
      final rest = lines.skip(i + 1).take(3).toList();
      final plain = rest.where((line) => !_changeCode.hasMatch(line)).toList();
      final codes = [
        for (final line in rest)
          for (final code in _changeCode.allMatches(line))
            '${code.group(1)}${code.group(2)}',
      ];

      courses.add(
        Course(
          name: lines[i - 1],
          teacher: plain.isEmpty ? '' : plain[0],
          room: plain.length > 1 ? plain[1] : '',
          day: _weekdayOf[match.group(1)]!,
          sections: [
            for (var section = periodStart; section <= periodEnd; section++)
              section,
          ],
          weeks: weeks,
          rawWeeks:
              '{第$weekStart${weekEnd == weekStart ? '' : '-$weekEnd'}周'
              '${parity == null ? '' : '|$parity'}}',
          rawPeriod: '第$periodStart-$periodEnd节',
          flag: codes.join('、'),
          note: codes.isEmpty ? '' : '调停课编号：${codes.join('、')}',
        ),
      );
      i += 1 + rest.length;
    }
    return courses;
  }

  /// 页底调、停（补）课信息表 → notes。
  static List<String> _changeNotes(dom.Document document) {
    final flat = <String>[];
    for (final cell in document.querySelectorAll('td')) {
      final lines = _cellLines(cell);
      if (lines.isNotEmpty) flat.add(lines.first);
    }
    final notes = <String>[];
    final codePattern = RegExp(r'^[调停补]\w+$');
    for (var i = 0; i + 3 < flat.length; i++) {
      if (!codePattern.hasMatch(flat[i])) continue;
      final appliedAt = i + 4 < flat.length ? flat[i + 4] : '';
      notes.add(
        '${flat[i]} ${flat[i + 1]}：原 ${flat[i + 2]} → 现 ${flat[i + 3]}'
        '${appliedAt.isEmpty ? '' : '（申请时间 $appliedAt）'}',
      );
    }
    return notes;
  }

  static String _semester(dom.Document document) {
    final match = RegExp(
      r'(\d{4})\s*-\s*(\d{4})\s*学年\s*第\s*([12一二])\s*学期',
    ).firstMatch(document.body?.text ?? '');
    if (match == null) return '';
    final term = switch (match.group(3)) { '一' => '1', '二' => '2', final t => t };
    return '${match.group(1)}-${match.group(2)}-$term';
  }

  /// 单元格文本按 <br> 拆行，去空白行。
  static List<String> _cellLines(dom.Element cell) {
    final lines = <String>[];
    final buffer = StringBuffer();
    void flush() {
      final text = buffer.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
      buffer.clear();
      if (text.isNotEmpty) lines.add(text);
    }

    void walk(dom.Node node) {
      if (node is dom.Text) {
        buffer.write(node.text);
      } else if (node is dom.Element) {
        if (node.localName == 'br') {
          flush();
          return;
        }
        for (final child in node.nodes) {
          walk(child);
        }
      }
    }

    for (final node in cell.nodes) {
      walk(node);
    }
    flush();
    return lines;
  }
}
