import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../student/student_numbers.dart';
import 'exam_record.dart';
import 'exam_time.dart';
import 'workbook.dart';

typedef ExamImport = ({
  Uint8List bytes,
  String source,
  String title,
  DateTime checked,
  List<int> localKey,
  ExamSessions? sessions,
});

List<ExamRecord> parseExamBook(ExamImport request) {
  final result = parseExamSheets(
    readWorkbook(request.bytes),
    title: request.title,
    source: request.source,
    checked: request.checked,
    fileVersion: sha256.convert(request.bytes).toString(),
    numbers: StudentNumbers(request.localKey),
    sessions: request.sessions,
  );
  if (result.isEmpty) throw const FormatException('未找到有效学生考试表');
  return result;
}

enum _Field {
  course,
  who,
  grade,
  department,
  major,
  group,
  range,
  id,
  when,
  date,
  slot,
  start,
  end,
  room,
  seat,
  kind,
  notes,
}

final _labels = <_Field, RegExp>{
  _Field.course: RegExp(
    r'^(?:考试|开考|考核)?(?:课程|科目|科目名称|课程名称|课程名|科目名|课名|课程全称|考试科目名称)$',
  ),
  _Field.who: RegExp(
    r'^(?:参加考试学生|参加考试学生情况|参加考试学生名单|考试对象|考试学生|参加对象|考生范围|学生范围|考试年级|年级专业班级|参加考试班级|考试班级及学号|考试班级及人数|考试班级|考试专业班级|年级班级|专业班级|考生|班级及学号|参加班级|年级专业|考试年级及专业|适用对象)$',
  ),
  _Field.grade: RegExp(r'^(?:入学)?年级$'),
  _Field.department: RegExp(r'^(?:学生院系|考生院系|所属院系)$'),
  _Field.major: RegExp(r'^(?:所属|考试)?专业(?:名称)?$'),
  _Field.group: RegExp(r'^(?:行政)?班级(?:名称)?$'),
  _Field.id: RegExp(r'^(?:学生|完整|考生)?学号$'),
  _Field.range: RegExp(r'^(?:学号范围|号段|学号段|学号号段|学号区间|学号尾号)$'),
  _Field.when: RegExp(r'^(?:考试时间|考试日期及时间|考试日期时间|考试时间及场次|时间|补考时间|缓考时间|考核时间)$'),
  _Field.date: RegExp(r'^(?:考试|开考|考核)?(?:日期|月日)$'),
  _Field.slot: RegExp(r'^(?:考试|具体)?(?:场次|时段|时间段|节次)$'),
  _Field.start: RegExp(r'^(?:起始时间|开始时间|开考时间|开始)$'),
  _Field.end: RegExp(r'^(?:结束时间|结束|终止时间|交卷时间)$'),
  _Field.room: RegExp(
    r'^(?:地点|考场|考场号|考室|考试地点|考试教室|考试场地|考试考场|考场地点|考试校区|楼栋|教室|考场安排)$',
  ),
  _Field.seat: RegExp(r'^(?:个人)?座位号?$|^座号$'),
  _Field.kind: RegExp(r'^(?:考试性质|考试类型|考试类别|性质)$'),
  _Field.notes: RegExp(
    r'^(?:备注|说明|考核方式|开闭卷|考试形式|考试方式|监考方式|考试要求|特殊要求|考试状态|状态)$',
  ),
};
String _strip(String s) =>
    s.replaceAll(RegExp(r'[\s\u200b：:、/（）()\uFEFF]'), '');
_Field? _field(String value) {
  final text = _strip(value);
  if (text.isEmpty || text.length > 20) return null;
  for (final e in _labels.entries) {
    if (e.value.hasMatch(text)) return e.key;
  }
  return null;
}

typedef _Layout = ({Map<_Field, List<int>> columns, int firstData});
_Layout? _findHeader(List<List<String>> rows, int start) {
  final columns = <_Field, List<int>>{};
  var last = start;
  for (var r = start; r < rows.length && r < start + 4; r++) {
    final fields = <_Field, List<int>>{};
    final row = rows[r];
    for (int c = 0; c < row.length; c++) {
      final f = _field(row[c]);
      if (f != null) (fields[f] ??= []).add(c);
    }
    if (fields.isEmpty || (r == start && fields.length < 2)) break;
    if (r > start &&
        fields.length < 2 &&
        !fields.keys.any(
          (k) => const {
            _Field.date,
            _Field.slot,
            _Field.start,
            _Field.end,
          }.contains(k),
        )) {
      break;
    }
    for (final entry in fields.entries) {
      // 下层表头优先；一个跨列的“考试时间”不能重复读到子列的场次。
      for (final cols in columns.values) {
        cols.removeWhere(entry.value.contains);
      }
      columns[entry.key] = entry.value;
    }
    last = r;
  }
  columns.removeWhere((_, v) => v.isEmpty);
  bool hasAny(Set<_Field> fields) => fields.any(columns.containsKey);
  if (!columns.containsKey(_Field.course) ||
      !hasAny({
        _Field.who,
        _Field.id,
        _Field.group,
        _Field.major,
        _Field.grade,
      }) ||
      !hasAny({_Field.when, _Field.date, _Field.start, _Field.slot})) {
    return null;
  }
  return (columns: columns, firstData: last + 1);
}

final _nonStudent = RegExp(
  '送卷|押卷|接卷|监考人员|监考安排|巡考|巡视人员|值班表|试卷交接|领取试卷|考务人员|工作人员|监考表|考务安排',
);
final _retake = RegExp(r'重补修|重修|补修');
final _explicitCancel = RegExp(
  r'^(?:已|现|决定|本场考试|本场|本次考试)?取消(?:本场|该场|考试|本场考试|该场考试)?[。！!]?$|^停考$',
);
final _idToken = RegExp(r'【ID[A-P]{64}】');

ExamKind _kind(String text) {
  if (_retake.hasMatch(text)) return ExamKind.retake;
  if (text.contains('缓考')) return ExamKind.deferred;
  if (text.contains('补考')) return ExamKind.makeup;
  return ExamKind.normal;
}

typedef _Part = ({ExamKind kind, String audience, bool separate});
List<_Part> _participants(String who, ExamKind main) {
  final marker = RegExp(r'重补修|重修|补修|补考|缓考');
  // 尾缀写法的年级、专业属于其后的重修人数，不能附到前一组正常考生。
  // 例如「25商英2班，24商英重修2人」先改为「25商英2班，重修24商英2人」。
  who=who.replaceAllMapped(RegExp(
    r'(^|[,，、;；])\s*((?:(?:20)?[12]\d级?)?[一-龥]{2,14}?(?:[（(]专?升本[）)])?(?:\d{1,2}班)?)(重补修|重修|补修|补考|缓考)(?=\s*(?:\d|【|[（(]|$))'),
    (m)=>RegExp('排除|不含|不参加|无需|除外').hasMatch(m[2]!)?m[0]!:'${m[1]}${m[3]}${m[2]}');
  final parts = <_Part>[];
  var from = 0;
  var kind = main;
  void add(int end) {
    var section = who
        .substring(from, end)
        .replaceAll(RegExp(r'^[,，、；;：:。\s]+|[,，、；;：:。\s]+$'), '');
    if (kind!=ExamKind.normal){
      section=section.replaceAllMapped(marker,(m)=>_kind(m[0]!)==kind?'':m[0]!);
    }
    if (section.isEmpty) return;
    parts.add((kind: kind, audience: section, separate: from > 0));
  }

  for (final m in marker.allMatches(who)) {
    if (m.start > 0 &&
        RegExp(r'(?:不含|不包括|无需|除)$').hasMatch(who.substring(0, m.start))) {
      continue;
    }
    final next = _kind(m[0]!);
    if (next == kind) continue;
    // 「英语重修」等尾缀属于该对象本身，不能把“英语”生成正常考试。
    if (m.end == who.length && from == 0 && !who.contains(RegExp('[,，;；]'))) {
      kind = next;
      add(m.start);
      return parts;
    }
    add(m.start);
    kind = next;
    from = m.end;
  }
  add(who.length);
  if (parts.isEmpty) parts.add((kind: kind, audience: who, separate: false));
  return parts;
}

List<ExamRecord> parseExamSheets(
  List<WorkbookSheet> sheets, {
  required String title,
  required String source,
  required DateTime checked,
  required StudentNumbers numbers,
  String fileVersion = '',
  ExamSessions? sessions,
}) {
  final found = <String, ExamRecord>{};
  for (final sheet in sheets) {
    if (_nonStudent.hasMatch(sheet.name)) continue;
    final rows = sheet.rows;
    _Layout? layout;
    var header = 0;
    for (; header < rows.length && header < 40; header++) {
      layout = _findHeader(rows, header);
      if (layout != null) break;
    }
    if (layout == null) continue;
    final before = rows
        .take(header)
        .map((row) => row.where((v) => v.isNotEmpty).toSet().join(' '))
        .join('\n');
    if (before.length > 60000) throw const FormatException('表头过长');
    final sheetTitle = before
        .split('\n')
        .firstWhere((line) => line.contains('学年'), orElse: () => '');
    if (_nonStudent.hasMatch(sheetTitle) && !sheetTitle.contains('考试安排')) {
      continue;
    }
    final term =
        SchoolTerm.fromTitle(sheetTitle) ??
        SchoolTerm.fromTitle(sheet.name) ??
        SchoolTerm.fromTitle(title);
    final commonTimes = ExamSessions.from(
      term,
      before
          .split('\n')
          .where((s) => s.contains('上午') || s.contains('下午'))
          .join(' '),
      notice: sessions,
    );
    for (int i = layout.firstData; i < rows.length; i++) {
      final row = rows[i];
      String cell(_Field field) {
        final values = <String>{};
        for (final col in layout!.columns[field] ?? const <int>[]) {
          if (col < row.length && row[col].trim().isNotEmpty) {
            values.add(row[col].trim());
          }
        }
        return values.join(' ');
      }

      String combine(List<String> fields) =>
          fields.where((v) => v.isNotEmpty).toSet().join(' ');
      final course = StudentNumbers.display(cell(_Field.course));
      if (course.isEmpty ||
          _field(course) == _Field.course ||
          RegExp(r'^(?:说明|备注|合计|共计|小计)[:：]?$').hasMatch(course)) {
        continue;
      }
      final start = cell(_Field.start), end = cell(_Field.end);
      final actual = combine([
        cell(_Field.date),
        cell(_Field.when),
        cell(_Field.slot),
        if (start.isNotEmpty || end.isNotEmpty) '$start-$end',
      ]);
      final grade = StudentNumbers.display(cell(_Field.grade));
      final rawClass = cell(_Field.group);
      final rawRange = cell(_Field.range);
      final individual = numbers.protect(cell(_Field.id));
      final audience = numbers.protect(
        combine([
          cell(_Field.department),
          cell(_Field.major),
          RegExp(r'^\d{1,2}$').hasMatch(rawClass) ? '$rawClass班' : rawClass,
          cell(_Field.who),
          if (rawRange.isNotEmpty) '学号$rawRange',
          individual,
        ]),
      );
      if (audience.isEmpty && grade.isEmpty) continue;
      final room = StudentNumbers.display(cell(_Field.room));
      final remark = StudentNumbers.display(cell(_Field.notes));
      final kindText = cell(_Field.kind);
      final kind = _kind(
        [
          kindText,
          course,
          sheet.name,
          sheetTitle,
          title,
        ].firstWhere((s) => _kind(s) != ExamKind.normal, orElse: () => ''),
      );
      final rawTime = StudentNumbers.display(actual);
      final date = examDate(rawTime, term);
      final range = commonTimes.resolve(rawTime);
      final notes = combine([
        kindText,
        remark,
        if (course.contains('开卷')) '开卷',
        if (course.contains('免监考')) '免监考',
      ]);
      final hasBoth = kind == ExamKind.makeup || kind == ExamKind.deferred;
      final unclearKind =
          hasBoth &&
          '$kindText${sheet.name}$title'.contains('补考') &&
          '$kindText${sheet.name}$title'.contains('缓考') &&
          kindText.isEmpty &&
          !RegExp('补考|缓考').hasMatch(audience);
      for (final part in _participants(audience, kind)) {
        final tokens = _idToken.allMatches(part.audience);
        final seat = cell(_Field.seat);
        final seatOwner = seat.isNotEmpty && tokens.length == 1 &&
                (individual==tokens.first[0] || part.audience.trim()==tokens.first[0])
            ? tokens.first[0]!
            : '';
        final record = ExamRecord(
          course: course,
          term: term?.key ?? '',
          kind: part.kind,
          day: date,
          time: range,
          session: rawTime,
          room: room,
          audience: part.audience,
          grade: part.separate ? '' : grade,
          seat: seatOwner.isEmpty ? '' : StudentNumbers.display(seat),
          seatOwner: seatOwner,
          notes: StudentNumbers.display(notes),
          source: source,
          sourceName: StudentNumbers.display('$title · ${sheet.name}'),
          updated: checked,
          fileVersion: fileVersion,
          cancelled: _explicitCancel.hasMatch(_strip(remark)),
          uncertainty: unclearKind ? '补考、缓考合并公布，需核实考试性质' : '',
        );
        found[record.version] = record;
        if (found.length > 16000) throw const FormatException('考试记录过多');
      }
    }
  }
  return found.values.toList();
}
