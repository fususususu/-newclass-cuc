import 'dart:convert';

import 'package:http/http.dart' as http;

/// 协和官网教务部通知页：校历/教学安排以官网通知为准。
const officialCalendarUrl = 'https://cuc.fjnu.edu.cn/jw/';

class OfficialNotice {
  const OfficialNotice(this.title, this.url);
  final String title;
  final String url;
}

const _keywords = ['校历', '教学安排', '开学', '放假', '考试安排', '期末考试'];

/// 从教务部列表页解析校历相关通知（标题含关键词），按出现顺序去重。
List<OfficialNotice> parseOfficialNotices(String html) {
  final result = <OfficialNotice>[];
  final seen = <String>{};
  final pattern = RegExp(
    r'href="([^"]+)"[^>]*?(?:title="([^"]+)"[^>]*)?>([^<]*)',
  );
  for (final match in pattern.allMatches(html)) {
    final href = match.group(1) ?? '';
    final title = (match.group(2) ?? match.group(3) ?? '').trim();
    if (title.isEmpty || !_keywords.any(title.contains)) continue;
    final url = href.startsWith('http')
        ? href
        : 'https://cuc.fjnu.edu.cn${href.startsWith('/') ? '' : '/'}$href';
    if (!seen.add(url)) continue;
    result.add(OfficialNotice(title, url));
  }
  return result;
}

/// 从通知正文提取开学/上课日期；找不到可信日期返回 null。
DateTime? extractTermStart(String text) {
  final clean = text
      .replaceAll(RegExp(r'<[^>]+>'), ' ')
      .replaceAll('&nbsp;', ' ');
  final pattern = RegExp(
    r'(\d{4})年\s*(\d{1,2})月\s*(\d{1,2})日[^。；\n]{0,24}?(开学|上课|报到|注册)',
  );
  final reverse = RegExp(
    r'(开学|上课|报到|注册)[^。；\n]{0,24}?(\d{4})年\s*(\d{1,2})月\s*(\d{1,2})日',
  );
  for (final match in pattern.allMatches(clean)) {
    final date = _valid(match.group(1), match.group(2), match.group(3));
    if (date != null) return date;
  }
  for (final match in reverse.allMatches(clean)) {
    final date = _valid(match.group(2), match.group(3), match.group(4));
    if (date != null) return date;
  }
  return null;
}

DateTime? _valid(String? y, String? m, String? d) {
  final year = int.tryParse(y ?? '');
  final month = int.tryParse(m ?? '');
  final day = int.tryParse(d ?? '');
  if (year == null || month == null || day == null) return null;
  if (year < 2024 || year > 2035 || month < 1 || month > 12) return null;
  final date = DateTime(year, month, day);
  if (date.month != month || date.day != day) return null;
  return date;
}

class OfficialCalendarResult {
  const OfficialCalendarResult({
    required this.notices,
    required this.fetchedAt,
    this.termStart,
  });
  final List<OfficialNotice> notices;
  final DateTime fetchedAt;
  final DateTime? termStart;
}

Future<String> _get(http.Client client, String url) async {
  final response = await client
      .get(
        Uri.parse(url),
        headers: const {
          'User-Agent':
              'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
              'Chrome/120.0 Mobile Safari/537.36',
        },
      )
      .timeout(const Duration(seconds: 6));
  if (response.statusCode != 200) {
    throw FormatException('官网返回 ${response.statusCode}');
  }
  return utf8.decode(response.bodyBytes, allowMalformed: true);
}

/// 查询官网校历相关通知并尝试解析开学日；失败抛错由调用方静默回退。
Future<OfficialCalendarResult> fetchOfficialCalendar({
  http.Client? client,
  DateTime Function() clock = DateTime.now,
}) async {
  final own = client == null;
  final httpClient = client ?? http.Client();
  try {
    final html = await _get(httpClient, officialCalendarUrl);
    final notices = parseOfficialNotices(html);
    DateTime? termStart;
    for (final notice in notices.take(2)) {
      try {
        termStart = extractTermStart(await _get(httpClient, notice.url));
      } catch (_) {
        termStart = null;
      }
      if (termStart != null) break;
    }
    return OfficialCalendarResult(
      notices: notices,
      fetchedAt: clock(),
      termStart: termStart,
    );
  } finally {
    if (own) httpClient.close();
  }
}
