import 'dart:convert';
import 'dart:typed_data';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import '../../core/exams/exam_parser.dart';
import '../../core/exams/exam_record.dart';
import '../../core/exams/exam_time.dart';
import '../../core/exams/workbook.dart';
import '../../core/student/student_numbers.dart';
import 'notice_insights.dart';
import 'notices.dart';

typedef PageRequest = ({
  NoticeItem item,
  Uint8List bytes,
  List<int> key,
  DateTime now,
});
typedef OfficialPage = ({
  NoticeInfo info,
  List<ExamRecord> rows,
  ExamSessions? sessions,
});

String _text(Element element) =>
    element.text.replaceAll(RegExp(r'\s+'), '').trim();

/// 兼容 HTML 表格的行列合并，不向下一行填充未标明合并的空单元格。
List<List<String>> _table(Element table) {
  final rows = <List<String>>[];
  final merged = <(int, int), String>{};
  for (final tr in table.querySelectorAll('tr')) {
    if (rows.length >= 2500) throw const FormatException('表格过长');
    final r = rows.length;
    final values = <String>[];
    void fill() {
      while (merged.containsKey((r, values.length))) {
        values.add(merged.remove((r, values.length))!);
      }
    }

    for (final cell in tr.children.where(
      (e) => e.localName == 'td' || e.localName == 'th',
    )) {
      fill();
      final colSpan = int.tryParse(cell.attributes['colspan'] ?? '1') ?? 1;
      final rowSpan = int.tryParse(cell.attributes['rowspan'] ?? '1') ?? 1;
      if (rowSpan > 2500 ||
          colSpan > 100 ||
          values.length + colSpan > 100 ||
          merged.length + rowSpan * colSpan > 120000) {
        throw const FormatException('合并区域超过限制');
      }
      final text = _text(cell);
      for (int c = 0; c < colSpan; c++) {
        for (int offset = 1; offset < rowSpan; offset++) {
          merged[(r + offset, values.length)] = text;
        }
        values.add(text);
      }
    }
    fill();
    rows.add(values);
  }
  return rows;
}

OfficialPage inspectPage(PageRequest job) {
  final raw = utf8.decode(job.bytes, allowMalformed: true);
  final body = parseNoticeBody(raw);
  final document = html.parse(raw);
  final article =
      document.querySelectorAll('.wp_articlecontent').lastOrNull ??
      document.querySelector(
        'article, .article-content, #content, .entry-content',
      );
  if (body.isEmpty || article == null) throw const FormatException('未找到正文');
  final title0 = document
      .querySelector('h1.arti_title, .article-title, .arti_title')
      ?.text
      .trim();
  final item = job.item;
  final title = title0 != null && title0.isNotEmpty
      ? StudentNumbers.display(title0)
      : item.title;
  final current = NoticeItem(
    sourceId: item.sourceId,
    title: title,
    url: item.url,
    columnName: item.columnName,
    date: item.date,
  );
  final numbers = StudentNumbers(job.key);
  final signature = campusDigest([
    title,
    _text(article),
    body.attachments,
    body.links,
    body.images,
  ]);
  final info = inspectNotice(
    current,
    body,
    numbers,
    job.now,
    version: signature,
  );
  final rows = <ExamRecord>[];
  ExamSessions? sessions;
  if (info.category == NoticeCategory.exam) {
    final term = SchoolTerm.fromTitle(title);
    final tableHeaders = article
        .querySelectorAll('p')
        .map(_text)
        .where(
          (t) =>
              t.contains('上午') &&
              t.contains('下午') &&
              t.contains(RegExp(r'\d[:：]\d\d')),
        )
        .join(' ');
    sessions = ExamSessions.from(term, tableHeaders);
    final sheets = <WorkbookSheet>[];
    for (final table in article.querySelectorAll('table').take(16)) {
      final grid = _table(table);
      if (grid.isEmpty) continue;
      final context = <String>[];
      Element? previous = table.previousElementSibling;
      for (
        var i = 0;
        previous != null && i < 5 && previous.localName != 'table';
        i++
      ) {
        context.insert(0, _text(previous));
        previous = previous.previousElementSibling;
      }
      final heading = context.join();
      final isSupplement = RegExp('补考|缓考').hasMatch(heading);
      if (title.contains('工作安排') &&
          !isSupplement &&
          grid
              .take(4)
              .expand((r) => r)
              .every((v) => !RegExp('考场|地点|考室').hasMatch(v))) {
        // 公共课概览不能覆盖独立的总考表。没有考场的概览保留在公告中。
        continue;
      }
      final name = isSupplement
          ? heading.contains('补考') && heading.contains('缓考')
                ? '补考、缓考'
                : heading.contains('补考')
                ? '补考'
                : '缓考'
          : '考试安排';
      sheets.add((
        name: name,
        rows: [
          if (heading.isNotEmpty) [heading],
          ...grid,
        ],
      ));
    }
    rows.addAll(
      parseExamSheets(
        sheets,
        title: title,
        source: item.url,
        checked: job.now,
        numbers: numbers,
        sessions: sessions,
        fileVersion: signature,
      ),
    );
  }
  return (info: info, rows: rows, sessions: sessions);
}

/// 只有明确对象、课程、学期且唯一命中才按变更通知修订原行。
/// 多考场或语义不明时保留原表，另在通知中心提示核实。
List<ExamRecord> applyExamNotice(List<ExamRecord> records, NoticeInfo info) {
  if (info.category != NoticeCategory.exam ||
      !RegExp('取消|变更|调整|更正|停考').hasMatch(info.item.title)) {
    return records;
  }
  final lines = info.body.paragraphs.join('\n').replaceAll(RegExp('[ 　]'), '');
  String field(String name) =>
      RegExp('(?:$name)[:：]([^，；。\\n]+)').firstMatch(lines)?[1]?.trim() ?? '';
  final course = field('课程名称|考试科目|考试课程').replaceAll(RegExp('[《》]'), '');
  final room = field('原考场|原考试地点');
  final origin = field('原考试时间|原时间');
  final term = SchoolTerm.fromTitle(info.item.title);
  if (course.isEmpty || term == null || info.target.isEmpty) return records;
  final originalDay = examDate(origin, term);
  final matches = records
      .where(
        (e) =>
            !e.manual &&
            e.course == course &&
            e.term == term.key &&
            e.audience.replaceAll(' ', '') == info.target.replaceAll(' ', '') &&
            (room.isEmpty || e.room == room) &&
            (originalDay == null || e.day == originalDay),
      )
      .toList();
  if (matches.length != 1) return records;
  final e = matches.single;
  final cancelled =
      RegExp(r'^(?:已)?取消(?:考试)?$|^停考$').hasMatch(field('考试状态|处理意见|变更内容')) ||
      RegExp(r'(?:现决定|决定|现)取消(?:本场|本次|该场|本门课程)考试[。\n！]').hasMatch(lines);
  final after = field('调整后考试时间|变更后时间|新考试时间|调整后时间');
  final nextRoom = field('调整后考场|新考场|调整后考试地点|变更后地点');
  final note = field('调整后备注|新备注');
  if (!cancelled && after.isEmpty && nextRoom.isEmpty && note.isEmpty) {
    return records;
  }
  final day = examDate(after, term);
  final time = ExamSessions.from(term, '').resolve(after);
  if (!cancelled && after.isNotEmpty && (day == null || time == null)) {
    return records;
  }
  final replacement = e.revise({
    'cancelled': cancelled,
    'updated': info.checked.toIso8601String(),
    if (nextRoom.isNotEmpty) 'room': nextRoom,
    if (note.isNotEmpty) 'notes': note,
    if (after.isNotEmpty && day != null && time != null) ...{
      'day': day.toIso8601String(),
      'start': time.start,
      'end': time.end,
      'session': after,
    },
  });
  if (replacement.version == e.version) return records;
  return [
    for (final old in records)
      if (old.id != e.id)
        old
      else
        replacement.revise({
          'history': [
            '${e.description} → ${replacement.description}\n${info.item.url}',
            ...e.history.take(9),
          ],
        }),
  ];
}
