/// 老正方成绩 / 考试页解析（协和教务）。
///
/// 成绩页 xscjcx.aspx、考试页 xskscx.aspx 是老正方标准页，
/// 表格列序以表头文字匹配，不依赖固定列号。
/// 注意：尚无协和内网真实页面样本验证，接入 UI 前需校园网实测。
library;

class GradeRecord {
  const GradeRecord({
    required this.courseName,
    this.year = '',
    this.term = '',
    this.credit = '',
    this.score = '',
    this.gradePoint = '',
    this.nature = '',
  });

  final String courseName;
  final String year;
  final String term;
  final String credit;
  final String score;
  final String gradePoint;
  final String nature;
}

class ExamRecord {
  const ExamRecord({
    required this.courseName,
    this.time = '',
    this.place = '',
    this.seat = '',
  });

  final String courseName;
  final String time;
  final String place;
  final String seat;
}

abstract final class ZhengfangRecords {
  static List<List<String>> _rows(String html) {
    final rowPattern = RegExp(r'<tr[^>]*>(.*?)</tr>', dotAll: true, caseSensitive: false);
    final cellPattern = RegExp(r'<t[dh][^>]*>(.*?)</t[dh]>', dotAll: true, caseSensitive: false);
    return [
      for (final row in rowPattern.allMatches(html))
        [
          for (final cell in cellPattern.allMatches(row.group(1)!))
            _text(cell.group(1)!),
        ],
    ].where((r) => r.isNotEmpty).toList();
  }

  static String _text(String html) => html
      .replaceAll(RegExp(r'<[^>]+>'), '')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .trim();

  static Map<String, int> _header(List<List<String>> rows, String anchor) {
    for (final row in rows) {
      final index = row.indexWhere((c) => c.contains(anchor));
      if (index >= 0) {
        return {for (var i = 0; i < row.length; i++) row[i]: i};
      }
    }
    return const {};
  }

  static String _cell(List<String> row, Map<String, int> header, List<String> names) {
    for (final name in names) {
      final i = header[name];
      if (i != null && i < row.length) return row[i];
    }
    return '';
  }

  static List<GradeRecord> parseGrades(String html) {
    final rows = _rows(html);
    final header = _header(rows, '课程名称');
    if (header.isEmpty) return const [];
    final nameIndex = header['课程名称']!;
    return [
      for (final row in rows)
        if (row.length > nameIndex &&
            row[nameIndex].isNotEmpty &&
            row[nameIndex] != '课程名称')
          GradeRecord(
            courseName: row[nameIndex],
            year: _cell(row, header, ['学年']),
            term: _cell(row, header, ['学期']),
            credit: _cell(row, header, ['学分']),
            score: _cell(row, header, ['成绩']),
            gradePoint: _cell(row, header, ['绩点']),
            nature: _cell(row, header, ['课程性质']),
          ),
    ];
  }

  static List<ExamRecord> parseExams(String html) {
    final rows = _rows(html);
    final header = _header(rows, '考试时间');
    if (header.isEmpty) return const [];
    return [
      for (final row in rows)
        if (_cell(row, header, ['课程名称']).isNotEmpty &&
            _cell(row, header, ['课程名称']) != '课程名称')
          ExamRecord(
            courseName: _cell(row, header, ['课程名称']),
            time: _cell(row, header, ['考试时间']),
            place: _cell(row, header, ['考试地点', '地点']),
            seat: _cell(row, header, ['座位号']),
          ),
    ];
  }
}
