/// 教务日历使用校区当地墙钟时间。日期推断只使用该份考表自己的学年。
class SchoolTerm {
  const SchoolTerm(this.firstYear, this.term);
  final int firstYear;
  final int term;
  String get key => '$firstYear-${firstYear + 1}学年第${term == 1 ? '一' : '二'}学期';

  static SchoolTerm? fromTitle(String text) {
    final m = RegExp(r'(20\d\d)[\-—–－~～至/](20\d\d)学年(?:度)?第?([一二12])学期')
        .firstMatch(text.replaceAll(RegExp(r'\s+'), ''));
    if (m == null) return null;
    final year = int.parse(m[1]!);
    if (int.parse(m[2]!) != year + 1) return null;
    return SchoolTerm(year, {'一', '1'}.contains(m[3]) ? 1 : 2);
  }
}

typedef TimeRange = ({int start, int end});

String _compact(String text) => text
    .replaceAll(RegExp(r'(?<=\d)\s+(?=\d{1,2}[:：]\d{2})'), 'T')
    .replaceAll(RegExp(r'[\s\u200b]'), '')
    .replaceAllMapped(
      RegExp('[０-９]'),
      (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0xfee0),
    )
    .replaceAll('：', ':')
    .replaceAll(RegExp('[—–－~～至]'), '-');

final _dates = RegExp(
  r'(?<!\d)(?:(20\d{2})[年./-])?(\d{1,2})(?:月|[./-])(\d{1,2})(?:日|号)?(?![\d:])',
);
final _times = RegExp(r'(?<!\d)(\d{1,2}):(\d{2})[-到](\d{1,2}):(\d{2})(?!\d)');

DateTime? checkedDate(int year, int month, int day) {
  final date = DateTime(year, month, day);
  return date.year == year && date.month == month && date.day == day
      ? date
      : null;
}

DateTime? examDate(String text, SchoolTerm? term) {
  final source = _compact(text).replaceAll(_times, '');
  final dates = _dates.allMatches(source).toList();
  if (dates.length != 1 || RegExp(r'(?:日|号)-\d{1,2}(?:日|号)').hasMatch(source)) {
    return null;
  }
  final m = dates.single;
  final month = int.parse(m[2]!), day = int.parse(m[3]!);
  int? year = int.tryParse(m[1] ?? '');
  if (year == null && term != null) {
    if (month >= 9 && term.term == 1) year = term.firstYear;
    if (month <= 7 && (term.term == 2 || month <= 2)) year = term.firstYear + 1;
  }
  return year == null ? null : checkedDate(year, month, day);
}

TimeRange? _clock(RegExpMatch m, String phase) {
  int minute(int hourIndex) {
    var hour = int.parse(m[hourIndex]!);
    final mm = int.parse(m[hourIndex + 1]!);
    if (hour > 23 || mm > 59) return -1;
    if ((phase == '下午' || phase == '晚上' || phase == '晚间') &&
        hour >= 1 &&
        hour <= 11) {
      hour += 12;
    }
    return hour * 60 + mm;
  }

  final start = minute(1), end = minute(3);
  return start >= 0 && end > start && end - start <= 12 * 60
      ? (start: start, end: end)
      : null;
}

String _phase(String text) =>
    RegExp('上午|下午|晚上|晚间').allMatches(text).lastOrNull?[0] ?? '';

String _slot(String text) {
  final source = _compact(text);
  if (source.contains('上午')) return '上午';
  if (RegExp(r'下午[:(（第]*[①一1]').hasMatch(source)) return '下午①';
  if (RegExp(r'下午[:(（第]*[②二2]').hasMatch(source)) return '下午②';
  if (source.contains('下午')) return '下午';
  if (source.contains('晚上') || source.contains('晚间')) return '晚上';
  return '';
}

class ExamSessions {
  const ExamSessions(this.times);
  final Map<String, TimeRange> times;

  /// 仅本学期可引用 2026-11-18 教务部工作安排（c777a46241）。
  factory ExamSessions.from(
    SchoolTerm? term,
    String header, {
    ExamSessions? notice,
  }) {
    final map = <String, TimeRange>{
      if (term?.firstYear == 2026 && term?.term == 1) ...{
        '上午': (start: 570, end: 690),
        '下午①': (start: 840, end: 960),
        '下午②': (start: 990, end: 1110),
      },
      ...?notice?.times,
    };
    final source = _compact(header);
    final found = <String, List<TimeRange>>{};
    var phase = '', cursor = 0;
    for (final m in _times.allMatches(source)) {
      final label = source.substring(cursor, m.start);
      final title = _phase(label);
      if (title.isNotEmpty) phase = title;
      cursor = m.end;
      final range = _clock(m, phase);
      if (range == null || phase.isEmpty) continue;
      final key = phase == '下午' && label.contains('②')
          ? '下午②'
          : phase == '下午' && label.contains('①')
          ? '下午①'
          : phase;
      (found[key] ??= []).add(range);
    }
    for (final e in found.entries) {
      final distinct = e.value.toSet().toList();
      if (e.key == '下午' && distinct.length == 2) {
        map['下午①'] = distinct[0];
        map['下午②'] = distinct[1];
      } else if (distinct.length == 1) {
        map[e.key] = distinct.single;
      } else {
        map.remove(e.key);
      }
    }
    return ExamSessions(map);
  }

  TimeRange? resolve(String actual) {
    final source = _compact(actual);
    final ranges = _times.allMatches(source).toList();
    if (ranges.length == 1) {
      return _clock(
        ranges.single,
        _phase(source.substring(0, ranges.single.start)),
      );
    }
    if (ranges.length > 1 || RegExp(r'\d+:\d+|\d+点').hasMatch(source)) {
      return null;
    }
    final slot = _slot(actual);
    if (slot == '下午' && (times.containsKey('下午①') || times.containsKey('下午②'))) {
      return null;
    }
    return times[slot];
  }
}

String examClockLabel(int minute) =>
    '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}';
String examDateLabel(DateTime date) =>
    '${date.year}年${date.month}月${date.day}日 星期${'一二三四五六日'[date.weekday - 1]}';
String examTimeLabel(TimeRange? time) => time == null
    ? '时间待确认'
    : '${examClockLabel(time.start)}–${examClockLabel(time.end)}';
String examCountdown(DateTime? start, DateTime? end, DateTime now) {
  if (start == null || end == null) return '时间待确认';
  if (!now.isBefore(end)) return '已结束';
  if (!now.isBefore(start)) return '考试中';
  final minutes = (start.difference(now).inSeconds / 60).ceil();
  if (minutes >= 1440) {
    return '还有 ${minutes ~/ 1440} 天 ${minutes % 1440 ~/ 60} 小时';
  }
  if (minutes >= 60) return '还有 ${minutes ~/ 60} 小时 ${minutes % 60} 分钟';
  return minutes == 0 ? '即将开始' : '还有 $minutes 分钟';
}
