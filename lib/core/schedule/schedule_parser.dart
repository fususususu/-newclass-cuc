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
/// 页底另有调、停（补）课信息表（编号/课程/原上课时间地点教师/
/// 现上课时间地点教师/申请时间），合并进 [ScheduleData.notes]，并按
/// 编号匹配课程、按原/现时间拆分周次：停课只在受影响周标「停课」，
/// 调课原周标「调·提前/推迟至周X」、现时间周生成「调·原周X」课程，
/// 补课只在目标周生成「补·原周X」课程；其余周次保持正常无标记。
/// 完整原/现时间地点教师与提前/推迟方向写入 [Course.note] 供详情页
/// 展示。无法匹配课程或解析周次的记录不挂网格标记，只进 notes，
/// 编号在课程备注中如实保留。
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

    final parsed = <Course>[];
    for (final cell in table.querySelectorAll('td')) {
      parsed.addAll(_parseCell(_cellLines(cell)));
    }

    if (parsed.isEmpty) {
      throw const ScheduleParseException('课表页未解析到课程，请重试同步');
    }
    final semester = _semester(document);
    final records = _changeRecords(
      document,
      exclude: table,
      semesterStart: SemesterCalendar.defaultStart(semester),
    );
    final courses = _applyChanges(parsed, records, semester);
    final notes = [for (final record in records) record.noteLine];
    var weekCount = 0;
    for (final course in courses) {
      for (final week in course.weeks) {
        if (week > weekCount) weekCount = week;
      }
    }

    return ScheduleData(
      semester: semester,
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

  /// 页底调、停（补）课信息表 → 结构化记录。只认含原/现上课表头的表，
  /// 按行解析，绝不把主课表单元格扫进来冒充调停课；外层布局表套内层
  /// 表时同一行会重复出现，按编号+原/现时间去重，避免重复拆分/生成。
  static List<_ChangeRecord> _changeRecords(
    dom.Document document, {
    dom.Element? exclude,
    required DateTime semesterStart,
  }) {
    final records = <_ChangeRecord>[];
    final seen = <String>{};
    final codePattern = RegExp(r'[调停补][A-Za-z0-9]+');
    for (final table in document.querySelectorAll('table')) {
      if (identical(table, exclude)) continue;
      final text = table.text;
      if (!text.contains('原上课') && !text.contains('现上课')) continue;
      for (final row in table.querySelectorAll('tr')) {
        final cells = [
          for (final cell in row.querySelectorAll('td, th'))
            _cellLines(cell).join(' ').trim(),
        ];
        if (cells.length < 4) continue;
        final code = codePattern.firstMatch(cells[0])?.group(0);
        if (code == null) continue;
        final name = _normalize(cells[1]);
        final originalText = _normalize(cells[2]);
        final currentText = _normalize(cells[3]);
        if (!seen.add('$code|$name|$originalText|$currentText')) continue;
        var appliedAt = '';
        for (final cell in cells.skip(4)) {
          if (RegExp(r'\d{4}[-/]\d{1,2}[-/]\d{1,2}').hasMatch(cell)) {
            appliedAt = cell;
            break;
          }
        }
        if (appliedAt.isEmpty && cells.length > 4) appliedAt = cells[4];
        records.add(
          _ChangeRecord(
            code: code,
            name: name,
            originalText: originalText,
            currentText: currentText,
            appliedAt: appliedAt,
            original: _parseSlot(originalText, semesterStart),
            current: _parseSlot(currentText, semesterStart),
          ),
        );
      }
    }
    return records;
  }

  /// 解析原/现上课时间地点教师，兼容真实格式与常见变体：
  ///   周4第5节连上2节{第17-17周}/河西A1-403/张老师
  ///   第17周周四第5-6节 河西A1-403 张老师
  ///   2026-12-24 周四第5-6节/河西A1-403/张老师（日期按开学日换算周次）
  ///   12月24日第5,6节（年份按学期开学日推断）
  /// 空/无/未安排返回 null；解析不出周次时 weeks 为空，调用方只进
  /// notes 不挂标记。缺失的地点/教师保持空，不编造。
  static _ChangeSlot? _parseSlot(String rawText, DateTime semesterStart) {
    final text = _normalize(rawText).trim();
    if (text.isEmpty ||
        const {'无', '-', '—', '暂无', '未安排', '待定', '待补'}.contains(text)) {
      return null;
    }
    var weeks = <int>[];
    int? day;
    var sections = <int>[];
    DateTime? date;

    List<int> sectionsOf(String spec, String? consecutive) {
      var result = _expandNumbers(spec);
      final count = int.tryParse(consecutive ?? '');
      if (count != null && result.isNotEmpty) {
        result = [for (var k = 0; k < count; k++) result.first + k];
      }
      return result;
    }

    final courseMatch = _courseLine.firstMatch(text);
    if (courseMatch != null) {
      day = _weekdayOf[courseMatch.group(1)];
      sections = sectionsOf(courseMatch.group(2)!, courseMatch.group(3));
      final parity = courseMatch.group(5);
      weeks = [
        for (final week in _expandNumbers(courseMatch.group(4)!))
          if (parity == null ||
              (parity == '单' && week.isOdd) ||
              (parity == '双' && week.isEven))
            week,
      ];
    } else {
      final fullDate = RegExp(
        r'(\d{4})\s*[-/年]\s*(\d{1,2})\s*[-/月]\s*(\d{1,2})\s*日?',
      ).firstMatch(text);
      final shortDate = fullDate == null
          ? RegExp(r'(\d{1,2})\s*月\s*(\d{1,2})\s*日').firstMatch(text)
          : null;
      if (fullDate != null) {
        date = DateTime(
          int.parse(fullDate.group(1)!),
          int.parse(fullDate.group(2)!),
          int.parse(fullDate.group(3)!),
        );
      } else if (shortDate != null) {
        final month = int.parse(shortDate.group(1)!);
        final dayOfMonth = int.parse(shortDate.group(2)!);
        date = DateTime(semesterStart.year, month, dayOfMonth);
        // 第一学期 1 月的日期属于次年；明显早于开学则顺延一年。
        if (date.isBefore(
          SemesterCalendar.mondayOf(semesterStart)
              .subtract(const Duration(days: 30)),
        )) {
          date = DateTime(semesterStart.year + 1, month, dayOfMonth);
        }
      }
      final weekMatch = RegExp(r'第\s*([\d,、\-~至]+)\s*周').firstMatch(text);
      if (weekMatch != null) weeks = _expandNumbers(weekMatch.group(1)!);
      final dayMatch = RegExp(r'(?:周|星期)([一二三四五六日天1-7])').firstMatch(text);
      if (dayMatch != null) day = _weekdayOf[dayMatch.group(1)];
      final sectionMatch = RegExp(
        r'第\s*([\d,、\-~至]+)\s*节(?:\s*连上\s*(\d+)\s*节)?',
      ).firstMatch(text);
      if (sectionMatch != null) {
        sections = sectionsOf(sectionMatch.group(1)!, sectionMatch.group(2));
      }
      day ??= date?.weekday;
      if (weeks.isEmpty && date != null) {
        // 开学前或远超学期的日期不换算，避免误标到第 1 周。
        if (!date.isBefore(SemesterCalendar.mondayOf(semesterStart))) {
          final week = SemesterCalendar.weekForDate(date, semesterStart);
          if (week <= 30) weeks = [week];
        }
      }
    }
    weeks = weeks.where((week) => week >= 1 && week <= 30).toList();

    var room = '';
    var teacher = '';
    void classify(String token) {
      final value = token.trim().replaceAll(RegExp(r'^[，,、;；]+|[，,、;；]+$'), '');
      if (value.isEmpty ||
          value.contains('节') ||
          value.contains('周') ||
          RegExp(r'^\d{4}[-/年]\d{1,2}').hasMatch(value) ||
          RegExp(r'^\d{1,2}月\d{1,2}日?$').hasMatch(value)) {
        return;
      }
      if (room.isEmpty && _roomHint.hasMatch(value)) {
        room = value;
      } else if (teacher.isEmpty) {
        teacher = value;
      } else if (room.isEmpty) {
        room = value;
      }
    }

    for (final part in text.split('/')) {
      for (final token in part.trim().split(RegExp(r'\s+'))) {
        classify(token);
      }
    }
    return _ChangeSlot(
      weeks: weeks,
      day: day,
      sections: sections,
      room: room,
      teacher: teacher,
      date: date,
    );
  }

  /// 把调停补记录应用到课程列表：按编号（或课程名+星期/节次）匹配，
  /// 只拆分受影响周次，其余周次原样保留且无标记。
  static List<Course> _applyChanges(
    List<Course> parsed,
    List<_ChangeRecord> records,
    String semester,
  ) {
    final entries = [
      for (final course in parsed)
        _Entry(
          course.copyWith(flag: '', note: ''),
          course.flag.isEmpty
              ? <String>{}
              : course.flag.split('、').where((c) => c.isNotEmpty).toSet(),
        ),
    ];
    final semesterStart = SemesterCalendar.defaultStart(semester);
    for (final record in records) {
      _applyChange(entries, record, semesterStart, semester.isNotEmpty);
    }
    return [
      for (final entry in entries)
        if (entry.codes.isEmpty)
          entry.course
        else
          // 编号没有对应记录或周次无法确认：网格不挂标记，
          // 备注里如实保留编号，避免误标每一周。
          entry.course.copyWith(
            note: _appendNote(
              entry.course.note,
              '调停课编号：${entry.codes.join('、')}'
              '（未确认受影响周次，详见调停课信息）',
            ),
          ),
    ];
  }

  static void _applyChange(
    List<_Entry> entries,
    _ChangeRecord record,
    DateTime semesterStart,
    bool semesterKnown,
  ) {
    final description = _describe(record, semesterStart, semesterKnown);
    final original = record.original;
    final current = record.current;

    if (record.kind == '补') {
      // 补课只在目标周出现；原停课时间只作溯源，不改动原周课程
      // （原周是否停课由对应的停课记录决定，避免重复处理）。
      _generate(
        entries,
        record,
        current,
        _provenanceLabel('补', original, current),
        description,
        fallback: _sameNameCourse(entries, record.name),
      );
      return;
    }

    // 调/停必须能确认原周次并匹配到课程，否则只进 notes，
    // 绝不把标记挂到每一周，也不在现时间生成重复课程。
    if (original == null || original.weeks.isEmpty) return;
    final index = _matchIndex(entries, record, original);
    if (index == null) return;
    final entry = entries[index];
    final affected = entry.course.weeks.where(original.weeks.contains).toList();
    if (affected.isEmpty) return;
    final remaining = entry.course.weeks
        .where((week) => !original.weeks.contains(week))
        .toList();
    final codes = {...entry.codes}..remove(record.code);

    final flag = record.kind == '停'
        ? _cancelledLabel(original, current)
        : _movedLabel(original, current);
    entries[index] = _Entry(
      entry.course.copyWith(
        weeks: affected,
        flag: flag,
        note: _appendNote(entry.course.note, description),
      ),
      remaining.isEmpty ? codes : <String>{},
    );
    if (remaining.isNotEmpty) {
      entries.insert(
        index + 1,
        _Entry(entry.course.copyWith(weeks: remaining, flag: ''), codes),
      );
    }

    // 调课在现时间周生成课程；停课若已安排不同时间的补课且该时段
    // 尚无同名课程，也生成补课课程（现时间与正常课表重合时不重复）。
    if (current != null && !_sameSlot(original, current)) {
      _generate(
        entries,
        record,
        current,
        _provenanceLabel(record.kind == '调' ? '调' : '补', original, current),
        description,
        fallback: entry.course,
      );
    }
  }

  /// 在现/补课时间生成一门只出现在目标周的课程；目标时段已有同名
  /// 课程（课表已包含或已有补课记录生成）时不重复生成。
  static void _generate(
    List<_Entry> entries,
    _ChangeRecord record,
    _ChangeSlot? slot,
    String label,
    String description, {
    Course? fallback,
  }) {
    if (slot == null ||
        slot.weeks.isEmpty ||
        slot.day == null ||
        slot.sections.isEmpty) {
      return;
    }
    final name = record.name.isNotEmpty ? record.name : fallback?.name ?? '';
    if (name.isEmpty) return;
    for (final entry in entries) {
      final course = entry.course;
      if (!course.flag.startsWith('停') &&
          _sameName(course.name, name) &&
          course.day == slot.day &&
          course.sections.any(slot.sections.contains) &&
          course.weeks.any(slot.weeks.contains)) {
        return;
      }
    }
    final sections = slot.sections;
    entries.add(
      _Entry(
        Course(
          name: name,
          teacher: slot.teacher.isNotEmpty
              ? slot.teacher
              : fallback?.teacher ?? '',
          room: slot.room.isNotEmpty ? slot.room : fallback?.room ?? '',
          day: slot.day!,
          sections: sections,
          weeks: slot.weeks,
          rawWeeks: '{第${slot.weeks.join(',')}周}',
          rawPeriod:
              '第${sections.first}'
              '${sections.length > 1 ? '-${sections.last}' : ''}节',
          flag: label,
          note: description,
        ),
        <String>{},
      ),
    );
  }

  static int? _matchIndex(
    List<_Entry> entries,
    _ChangeRecord record,
    _ChangeSlot original,
  ) {
    int? best;
    var bestScore = -1;
    for (var i = 0; i < entries.length; i++) {
      final entry = entries[i];
      final course = entry.course;
      if (course.weeks.isEmpty || !course.weeks.any(original.weeks.contains)) {
        continue;
      }
      final byCode = entry.codes.contains(record.code);
      var score = byCode ? 100 : 0;
      if (_sameName(course.name, record.name)) score += 40;
      if (original.day != null && course.day == original.day) score += 10;
      if (original.sections.isNotEmpty &&
          course.sections.any(original.sections.contains)) {
        score += 10;
      }
      // 无编号命中时必须课程名一致且星期或节次对得上，才敢拆分。
      if (!byCode && score < 50) continue;
      if (score > bestScore) {
        best = i;
        bestScore = score;
      }
    }
    return best;
  }

  static Course? _sameNameCourse(List<_Entry> entries, String name) {
    for (final entry in entries) {
      if (_sameName(entry.course.name, name)) return entry.course;
    }
    return null;
  }

  static bool _sameName(String a, String b) {
    String clean(String value) =>
        _normalize(value).replaceAll(RegExp(r'\s+'), '');
    final left = clean(a);
    final right = clean(b);
    return left.isNotEmpty && left == right;
  }

  static bool _sameSlot(_ChangeSlot a, _ChangeSlot b) =>
      a.weeks.length == b.weeks.length &&
      a.weeks.every(b.weeks.contains) &&
      a.day == b.day &&
      a.sections.length == b.sections.length &&
      a.sections.every(b.sections.contains);

  static String _appendNote(String existing, String addition) =>
      existing.isEmpty ? addition : '$existing\n$addition';

  static String _dayName(int day) => '一二三四五六日'[day - 1];

  /// 现时间相对原时间的方向；任一端周次/星期未知时返回空，不编造。
  static String _direction(_ChangeSlot? original, _ChangeSlot? current) {
    if (original == null ||
        current == null ||
        original.weeks.isEmpty ||
        current.weeks.isEmpty ||
        original.day == null ||
        current.day == null) {
      return '';
    }
    int key(_ChangeSlot slot) =>
        (slot.weeks.first * 7 + slot.day!) * 100 +
        (slot.sections.isEmpty ? 0 : slot.sections.first);
    final diff = key(current) - key(original);
    if (diff > 0) return '推迟';
    if (diff < 0) return '提前';
    return '';
  }

  /// 时段短写：周X第N-M节；与参照周不同时带周次，如第18周周一第5-6节。
  static String _slotShort(
    _ChangeSlot slot, {
    List<int> referenceWeeks = const [],
  }) {
    final weekPart =
        slot.weeks.isNotEmpty &&
            referenceWeeks.isNotEmpty &&
            !slot.weeks.any(referenceWeeks.contains)
        ? '第${slot.weeks.first}周'
        : '';
    final sections = slot.sections;
    final sectionPart = sections.isEmpty
        ? ''
        : '第${sections.first}'
              '${sections.length > 1 ? '-${sections.last}' : ''}节';
    return '$weekPart周${_dayName(slot.day!)}$sectionPart';
  }

  /// 停课简标：原哪节停、补到什么时候（未安排则标待补）。
  static String _cancelledLabel(_ChangeSlot original, _ChangeSlot? current) {
    final from = original.day == null ? '' : '·原${_slotShort(original)}';
    if (current == null ||
        current.day == null ||
        _sameSlot(original, current)) {
      return '停$from·待补';
    }
    return '停$from→补到${_slotShort(current, referenceWeeks: original.weeks)}';
  }

  /// 调课原周简标：说明调到哪天哪节、提前还是推迟。
  static String _movedLabel(_ChangeSlot original, _ChangeSlot? current) {
    if (current?.day == null) return '调课';
    if (current!.day == original.day &&
        current.weeks.length == original.weeks.length &&
        current.weeks.every(original.weeks.contains) &&
        current.sections.isNotEmpty) {
      final sections = current.sections;
      return '调·改至第${sections.first}'
          '${sections.length > 1 ? '-${sections.last}' : ''}节';
    }
    final direction = _direction(original, current);
    return '调·${direction.isEmpty ? '' : direction}至'
        '${_slotShort(current, referenceWeeks: original.weeks)}';
  }

  /// 现/补课时间简标：原哪节、补/调到哪节，一眼看清来龙去脉。
  static String _provenanceLabel(
    String kind,
    _ChangeSlot? original,
    _ChangeSlot? current,
  ) {
    if (original?.day == null) return kind == '补' ? '补课' : '调课';
    final from = _slotShort(
      original!,
      referenceWeeks: current?.weeks ?? const [],
    );
    if (kind == '补' && current?.day != null) {
      return '补·原$from补到${_slotShort(current!)}';
    }
    return '$kind·原$from';
  }

  /// 详情页完整说明：原/现时间地点教师对比 + 提前/推迟方向；
  /// 缺失部分如实写未注明/未安排，不编造。
  static String _describe(
    _ChangeRecord record,
    DateTime semesterStart,
    bool semesterKnown,
  ) {
    final original = record.original;
    final current = record.current;
    final direction = _direction(original, current);
    final applied = record.appliedAt.isEmpty
        ? ''
        : '（申请时间 ${record.appliedAt}）';
    String slot(_ChangeSlot? value, String raw) =>
        _slotText(value, raw, semesterStart, semesterKnown);

    switch (record.kind) {
      case '停':
        final head =
            '停课（${record.code}）：原定 '
            '${slot(original, record.originalText)}';
        if (current == null) return '$head；尚未安排补课（待补）$applied';
        if (original != null && _sameSlot(original, current)) {
          return '$head；现时间与原定相同，未见新的补课安排$applied';
        }
        if (current.weeks.isEmpty) {
          return '$head；现安排 ${record.currentText}（未能解析周次）$applied';
        }
        return '$head；已安排补课 ${slot(current, record.currentText)}'
            '${direction.isEmpty ? '' : '（$direction）'}$applied';
      case '补':
        final from = original == null
            ? '原停课时间未注明'
            : '补 ${slot(original, record.originalText)} 的课';
        final to = current == null
            ? '现补课时间未注明'
            : '现 ${slot(current, record.currentText)}';
        return '补课（${record.code}）：$from；$to'
            '${direction.isEmpty ? '' : '（$direction补课）'}$applied';
      default:
        final from = '原 ${slot(original, record.originalText)}';
        final to = current == null
            ? '现时间未注明'
            : '现 ${slot(current, record.currentText)}';
        return '调课（${record.code}）：$from；$to'
            '${direction.isEmpty ? '' : '（$direction）'}$applied';
    }
  }

  static String _slotText(
    _ChangeSlot? slot,
    String raw,
    DateTime semesterStart,
    bool semesterKnown,
  ) {
    if (slot == null) return raw.isEmpty ? '未注明' : raw;
    final parts = <String>[];
    if (slot.weeks.isNotEmpty) {
      final weeks = slot.weeks;
      final contiguous =
          weeks.length > 1 && weeks.last - weeks.first + 1 == weeks.length;
      parts.add(
        contiguous ? '第${weeks.first}-${weeks.last}周' : '第${weeks.join('、')}周',
      );
    }
    if (slot.day != null) parts.add('周${_dayName(slot.day!)}');
    if (slot.sections.isNotEmpty) {
      final sections = slot.sections;
      parts.add(
        '第${sections.first}'
        '${sections.length > 1 ? '-${sections.last}' : ''}节',
      );
    }
    // 日期：原文带日期用原文日期；否则由已知学期开学日+周次+星期
    // 推算（学期未知时不推算，避免给出错误日期）。
    var date = slot.date;
    if (date == null &&
        semesterKnown &&
        slot.weeks.length == 1 &&
        slot.day != null) {
      date = SemesterCalendar.startOfWeek(
        semesterStart,
        slot.weeks.first,
      ).add(Duration(days: slot.day! - 1));
    }
    if (slot.room.isNotEmpty) parts.add(slot.room);
    if (slot.teacher.isNotEmpty) parts.add(slot.teacher);
    if (parts.isEmpty) return raw;
    final text = parts.join(' ');
    if (date == null) return text;
    // 日期紧跟节次：…第5-6节（12月24日）河西A1-403 张老师
    final dateText = '（${date.month}月${date.day}日）';
    final sectionEnd = text.indexOf('节 ');
    if (sectionEnd >= 0) {
      return text.replaceRange(sectionEnd + 1, sectionEnd + 2, dateText);
    }
    return '$text$dateText';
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

/// 解析过程中的课程条目：[codes] 为单元格里尚未处理完的调停课编号，
/// 处理完或无法确认后不进入最终 [Course.flag]。
class _Entry {
  _Entry(this.course, this.codes);

  final Course course;
  final Set<String> codes;
}

/// 页底调停补课表的一行结构化记录。
class _ChangeRecord {
  const _ChangeRecord({
    required this.code,
    required this.name,
    required this.originalText,
    required this.currentText,
    required this.appliedAt,
    required this.original,
    required this.current,
  });

  final String code;
  final String name;
  final String originalText;
  final String currentText;
  final String appliedAt;
  final _ChangeSlot? original;
  final _ChangeSlot? current;

  String get kind => code[0];

  String get noteLine =>
      '$code $name：原 $originalText → 现 $currentText'
      '${appliedAt.isEmpty ? '' : '（申请时间 $appliedAt）'}';
}

/// 原/现上课时间地点教师的解析结果；未知字段保持空/null。
class _ChangeSlot {
  const _ChangeSlot({
    required this.weeks,
    required this.day,
    required this.sections,
    required this.room,
    required this.teacher,
    required this.date,
  });

  final List<int> weeks;
  final int? day;
  final List<int> sections;
  final String room;
  final String teacher;
  final DateTime? date;
}
