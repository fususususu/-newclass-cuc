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

  // 真实老正方格式变体（均已在各校 xskbcx 页面出现）：
  //   周一第1-2节{第1-16周} / 周一第1,2节{第1-16周|单周}
  //   星期一第1、2节{第1-16周双周} / 周1第1节连上2节{第8周}
  //   周三第3,4节第1-16周（无花括号）/ 周次逗号列举{第1,3,5周}
  static final _courseLine = RegExp(
    r'(?:周|星期)([一二三四五六日天1-7])\s*第\s*([\d,、\-~至]+)\s*节'
    r'(?:\s*连上\s*(\d+)\s*节)?'
    r'\s*\{?\s*第\s*([\d,、\-~至]+)\s*周'
    r'(?:\s*\|?\s*([单双])\s*周?)?\s*\}?',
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
    '1': 1,
    '2': 2,
    '3': 3,
    '4': 4,
    '5': 5,
    '6': 6,
    '7': 7,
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

    if (courses.isEmpty) {
      throw const ScheduleParseException('课表页未解析到课程，请重试同步');
    }
    final notes = _changeNotes(document, exclude: table);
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
        ScheduleSlot(
          label: '9,10节',
          sections: [9, 10],
          timeRange: '18:30-20:10',
        ),
        ScheduleSlot(
          label: '11,12节',
          sections: [11, 12],
          timeRange: '20:20-22:00',
        ),
      ],
      courses: courses,
      notes: notes,
      fetchedAt: fetchedAt ?? DateTime.now(),
      weekCount: weekCount,
    );
  }

  /// 课表主表：按表头特征（星期一..星期日）+ 课程块数量评分选表，
  /// 不依赖单一 id；调停课表（含原/现上课时间、申请时间）绝不作主表。
  /// 外层布局表会包含内层主表全部文本，同分时取文本更短的内层表，
  /// 避免重复解析。
  static dom.Element? _timetable(dom.Document document) {
    dom.Element? best;
    var bestScore = -1;
    var bestLength = 1 << 62;
    for (final table in document.querySelectorAll('table')) {
      final text = table.text;
      if (text.contains('原上课') || text.contains('现上课')) continue;
      final weekdayHeaders = [
        '星期一',
        '星期二',
        '星期三',
        '星期四',
        '星期五',
        '星期六',
      ].where(text.contains).length;
      final courseMatches = _courseLine.allMatches(_normalize(text)).length;
      if (courseMatches == 0) continue;
      final score = weekdayHeaders * 1000 + courseMatches;
      if (score > bestScore ||
          (score == bestScore && text.length < bestLength)) {
        best = table;
        bestScore = score;
        bestLength = text.length;
      }
    }
    if (best != null) return best;
    // 无课程块命中时退回 id=Table1，由上层报未解析到课程。
    return document.querySelector('table#Table1');
  }

  /// 全角数字/标点归一化，避免真实页面全角写法漏匹配。
  static String _normalize(String text) {
    final buffer = StringBuffer();
    for (final rune in text.runes) {
      if (rune >= 0xFF10 && rune <= 0xFF19) {
        buffer.writeCharCode(rune - 0xFF10 + 0x30);
      } else if (rune == 0xFF0C) {
        buffer.write(',');
      } else if (rune == 0xFF5B || rune == 0x3010) {
        buffer.write('{');
      } else if (rune == 0xFF5D || rune == 0x3011) {
        buffer.write('}');
      } else {
        buffer.writeCharCode(rune);
      }
    }
    return buffer.toString();
  }

  /// 展开 "1,2" / "1-3" / "1、3、5" / "1~4" 形式的数字列举。
  static List<int> _expandNumbers(String spec) {
    final values = <int>{};
    for (final part in spec.split(RegExp(r'[,、]'))) {
      final range = RegExp(r'^(\d+)\s*[-~至]\s*(\d+)$').firstMatch(part.trim());
      if (range != null) {
        final a = int.parse(range.group(1)!);
        final b = int.parse(range.group(2)!);
        for (var v = a; v <= b; v++) {
          values.add(v);
        }
      } else {
        final v = int.tryParse(part.trim());
        if (v != null) values.add(v);
      }
    }
    return values.toList()..sort();
  }

  static final _roomHint = RegExp(
    r'[A-Za-z]\d|\d-\d|机房|实验室|田径场|体育馆|教室|教学楼|河西|西区|东区|楼|馆|场|苑|厅',
  );

  static List<Course> _parseCell(List<String> rawLines) {
    final lines = [for (final line in rawLines) _normalize(line)];
    final courses = <Course>[];
    var i = 0;
    while (i < lines.length) {
      final match = _courseLine.firstMatch(lines[i]);
      if (match == null) {
        i++;
        continue;
      }
      // 课程名：时间行上一行；若同行前缀带课程名则取前缀；
      // 都没有也保留课程（未命名），绝不丢课。
      var name = '';
      final prefix = lines[i].substring(0, match.start).trim();
      if (prefix.isNotEmpty && !_changeCode.hasMatch(prefix)) {
        name = prefix;
      } else if (i > 0 &&
          _courseLine.firstMatch(lines[i - 1]) == null &&
          !_changeCode.hasMatch(lines[i - 1])) {
        name = lines[i - 1];
      }
      if (name.isEmpty) name = '未命名课程';

      var sections = _expandNumbers(match.group(2)!);
      final consecutive = int.tryParse(match.group(3) ?? '');
      if (consecutive != null && sections.isNotEmpty) {
        sections = [for (var k = 0; k < consecutive; k++) sections.first + k];
      }
      final parity = match.group(5);
      final weeks = [
        for (final week in _expandNumbers(match.group(4)!))
          if (parity == null ||
              (parity == '单' && week.isOdd) ||
              (parity == '双' && week.isEven))
            week,
      ];

      // 其后为教师/教室/调停课编号（顺序不固定，按特征分类）。
      // 停止条件：下一行是时间行，或下一行是再下一门课的课程名
      // （其后紧跟时间行）——避免叠课被上一门吞掉。
      final codes = <String>[];
      var teacher = '';
      var room = '';
      var j = i + 1;
      var consumed = 0;
      while (j < lines.length && consumed < 4) {
        final line = lines[j];
        if (_courseLine.hasMatch(line)) break;
        if (j + 1 < lines.length && _courseLine.hasMatch(lines[j + 1])) {
          break; // 下一门课的课程名
        }
        consumed++;
        j++;
        for (final code in _changeCode.allMatches(line)) {
          codes.add('${code.group(1)}${code.group(2)}');
        }
        final plain = line.replaceAll(_changeCode, '').trim();
        if (plain.isEmpty) continue;
        if (room.isEmpty && _roomHint.hasMatch(plain)) {
          room = plain;
        } else if (teacher.isEmpty) {
          teacher = plain;
        } else if (room.isEmpty) {
          room = plain;
        }
      }

      courses.add(
        Course(
          name: name,
          teacher: teacher,
          room: room,
          day: _weekdayOf[match.group(1)]!,
          sections: sections,
          weeks: weeks,
          rawWeeks: '{第${match.group(4)}周${parity == null ? '' : '|$parity周'}}',
          rawPeriod:
              '第${sections.isEmpty ? '' : sections.first}'
              '${sections.length > 1 ? '-${sections.last}' : ''}节',
          flag: codes.join('、'),
          note: codes.isEmpty ? '' : '调停课编号：${codes.join('、')}',
        ),
      );
      i = j;
    }
    return courses;
  }

  /// 页底调、停（补）课信息表 → notes。只认含原/现上课表头的表，
  /// 按行解析，绝不把主课表单元格扫进来冒充调停课。
  static List<String> _changeNotes(
    dom.Document document, {
    dom.Element? exclude,
  }) {
    final notes = <String>[];
    final codePattern = RegExp(r'^[调停补][A-Za-z0-9]+$');
    for (final table in document.querySelectorAll('table')) {
      if (identical(table, exclude)) continue;
      final text = table.text;
      if (!text.contains('原上课') && !text.contains('现上课')) continue;
      for (final row in table.querySelectorAll('tr')) {
        final cells = [
          for (final cell in row.querySelectorAll('td, th'))
            _cellLines(cell).join(' '),
        ];
        if (cells.length < 4 || !codePattern.hasMatch(cells[0].trim())) {
          continue;
        }
        final appliedAt = cells.length > 4 ? cells[4] : '';
        notes.add(
          '${cells[0]} ${cells[1]}：原 ${cells[2]} → 现 ${cells[3]}'
          '${appliedAt.isEmpty ? '' : '（申请时间 $appliedAt）'}',
        );
      }
    }
    return notes;
  }

  static String _semester(dom.Document document) {
    final match = RegExp(r'(\d{4})\s*-\s*(\d{4})\s*学年\s*第\s*([12一二])\s*学期')
        .firstMatch(document.body?.text ?? '');
    if (match == null) return '';
    final term = switch (match.group(3)) {
      '一' => '1',
      '二' => '2',
      final t => t,
    };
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
