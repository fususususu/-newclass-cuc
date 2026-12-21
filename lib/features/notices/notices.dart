import 'dart:convert';
import 'dart:isolate';

import 'package:http/http.dart' as http;

/// 协和官网通知来源（教务部 + 各系子站通知栏目）。
/// 栏目 URL 于 2026-12-21 实测官网导航/列表页确认；苏迪系统结构，
/// 列表页 `/<系>/<栏目id>/list.htm`，正文 `/<系>/<年>/<月日>/c<栏目id>a<文章id>/page.htm`。
class NoticeSource {
  const NoticeSource({
    required this.id,
    required this.name,
    required this.columnName,
    required this.listUrl,
  });

  final String id;
  final String name;
  final String columnName;
  final String listUrl;

  /// 栏目 id，如 listUrl .../jw/777/list.htm -> 777。
  String get columnId =>
      RegExp(r'/(\d+)/list\.htm$').firstMatch(listUrl)?.group(1) ?? '';
}

abstract final class NoticeSources {
  static const all = <NoticeSource>[
    NoticeSource(
      id: 'jw',
      name: '教务部',
      columnName: '教学公告',
      listUrl: 'https://cuc.fjnu.edu.cn/jw/777/list.htm',
    ),
    NoticeSource(
      id: 'jfx',
      name: '经济与法学系',
      columnName: '通知公告',
      listUrl: 'https://cuc.fjnu.edu.cn/jfx/415/list.htm',
    ),
    NoticeSource(
      id: 'gsx',
      name: '国际商学系',
      columnName: '信息通知',
      listUrl: 'https://cuc.fjnu.edu.cn/gsx/1047/list.htm',
    ),
    NoticeSource(
      id: 'wcx',
      name: '文化产业系',
      columnName: '通知公告',
      listUrl: 'https://cuc.fjnu.edu.cn/wcx/348/list.htm',
    ),
    // 外语系子站无「通知公告」栏目，通知类内容在「公开公示」。
    NoticeSource(
      id: 'wyx',
      name: '外语系',
      columnName: '公开公示',
      listUrl: 'https://cuc.fjnu.edu.cn/wyx/851/list.htm',
    ),
    // 子站标题已更名为智能工程与先进技术学院（信息技术系）。
    NoticeSource(
      id: 'xj',
      name: '信息技术系',
      columnName: '通知公告',
      listUrl: 'https://cuc.fjnu.edu.cn/xj/711/list.htm',
    ),
    NoticeSource(
      id: 'glx',
      name: '管理学系',
      columnName: '通知公告',
      listUrl: 'https://cuc.fjnu.edu.cn/glx/654/list.htm',
    ),
    // 思政部子站标题已更名为马克思主义学院。
    NoticeSource(
      id: 'szb',
      name: '马克思主义学院',
      columnName: '通知公告',
      listUrl: 'https://cuc.fjnu.edu.cn/szb/152/list.htm',
    ),
    NoticeSource(
      id: 'gjxy',
      name: '国际教育学院',
      columnName: '通知公告',
      listUrl: 'https://cuc.fjnu.edu.cn/gjxy/723/list.htm',
    ),
  ];

  static NoticeSource byId(String id) =>
      all.firstWhere((s) => s.id == id, orElse: () => all.first);
}

class NoticeItem {
  const NoticeItem({
    required this.sourceId,
    required this.title,
    required this.url,
    this.date,
  });

  final String sourceId;
  final String title;
  final String url;
  final DateTime? date;

  String get id => url;

  Map<String, Object?> toJson() => {
    'sourceId': sourceId,
    'title': title,
    'url': url,
    'date': date?.toIso8601String(),
  };

  factory NoticeItem.fromJson(Map<String, dynamic> json) => NoticeItem(
    sourceId: json['sourceId'] as String? ?? 'jw',
    title: json['title'] as String? ?? '',
    url: json['url'] as String? ?? '',
    date: DateTime.tryParse(json['date'] as String? ?? ''),
  );
}

String _absUrl(String href) {
  if (href.startsWith('http://') || href.startsWith('https://')) {
    return href.replaceFirst('http://cuc.fjnu.edu.cn', 'https://cuc.fjnu.edu.cn');
  }
  return 'https://cuc.fjnu.edu.cn${href.startsWith('/') ? '' : '/'}$href';
}

String _cleanText(String raw) => raw
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// 解析通知列表页：只保留本栏目文章，标题+日期，最新在前。
List<NoticeItem> parseNoticeList(String html, NoticeSource source) {
  final pattern = RegExp(
    '''<a\\s[^>]*href=['"]([^'"]*?/c${source.columnId}a\\d+/page\\.htm)['"][^>]*>''',
    caseSensitive: false,
  );
  final titleAttr = RegExp(r'''title=['"]([^'"]+)['"]''');
  final datePattern = RegExp(r'(20\d\d)[-/](\d{1,2})[-/](\d{1,2})');
  final urlDate = RegExp(r'/(20\d\d)/(\d{2})(\d{2})/c\d+a\d+/page\.htm');
  final seen = <String>{};
  final items = <NoticeItem>[];
  for (final match in pattern.allMatches(html)) {
    final tag = match.group(0)!;
    final url = _absUrl(match.group(1)!);
    if (!seen.add(url)) continue;
    var title = titleAttr.firstMatch(tag)?.group(1) ?? '';
    if (title.trim().isEmpty) {
      final rest = html.substring(match.end);
      final end = rest.indexOf('</a>');
      if (end > 0) {
        title = rest.substring(0, end).replaceAll(RegExp(r'<[^>]+>'), '');
      }
    }
    title = _cleanText(title);
    if (title.isEmpty) continue;
    DateTime? date;
    final tail = html.substring(
      match.end,
      (match.end + 400).clamp(0, html.length),
    );
    final dm = datePattern.firstMatch(tail) ?? urlDate.firstMatch(url);
    if (dm != null) {
      date = DateTime(
        int.parse(dm.group(1)!),
        int.parse(dm.group(2)!),
        int.parse(dm.group(3)!),
      );
    }
    items.add(
      NoticeItem(sourceId: source.id, title: title, url: url, date: date),
    );
  }
  items.sort((a, b) {
    final da = a.date, db = b.date;
    if (da == null && db == null) return 0;
    if (da == null) return 1;
    if (db == null) return -1;
    return db.compareTo(da);
  });
  return items;
}

class NoticeBody {
  const NoticeBody({
    required this.paragraphs,
    required this.images,
    required this.attachments,
  });
  final List<String> paragraphs;
  final List<String> images;

  /// 附件名 -> URL（官网 _upload 文件，App 内展示名称与链接）。
  final Map<String, String> attachments;
}

/// 解析通知正文页：取 wp_articlecontent 正文区，段落纯文本+图片+附件。
NoticeBody parseNoticeBody(String html) {
  var scope = html;
  final marker = html.lastIndexOf('wp_articlecontent');
  if (marker >= 0) {
    final tagEnd = html.indexOf('>', marker);
    scope = html.substring(tagEnd >= 0 ? tagEnd + 1 : marker);
  }
  // 去掉页脚等正文之后区域的常见标记。
  for (final cut in ['wp-footer', 'Start||Footer', 'foot-link']) {
    final i = scope.indexOf(cut);
    if (i > 0) scope = scope.substring(0, i);
  }
  final images = <String>[];
  for (final m in RegExp(
    r'''<img[^>]+src=['"]([^'"]+)['"]''',
  ).allMatches(scope)) {
    final src = m.group(1)!;
    if (src.contains('icon_') || src.contains('/themes/')) continue;
    final url = _absUrl(src);
    if (!images.contains(url)) images.add(url);
  }
  final attachments = <String, String>{};
  for (final m in RegExp(
    r'''<a\s[^>]*href=['"]([^'"]*(?:_upload|/files/)[^'"]*)['"][^>]*>(.*?)</a>''',
    dotAll: true,
  ).allMatches(scope)) {
    final name = _cleanText(m.group(2)!.replaceAll(RegExp(r'<[^>]+>'), ''));
    if (name.isNotEmpty) attachments[name] = _absUrl(m.group(1)!);
  }
  scope = scope.replaceAll(RegExp(r'<[^>]*$'), '');
  final text = scope
      .replaceAll(RegExp(r'<script.*?</script>', dotAll: true), ' ')
      .replaceAll(RegExp(r'<style.*?</style>', dotAll: true), ' ')
      .replaceAll(RegExp(r'</(p|div|li|tr|h\d)>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]+>'), ' ');
  final paragraphs = <String>[];
  for (final line in text.split('\n')) {
    final clean = _cleanText(line);
    if (clean.isEmpty || clean == 'wp_articlecontent') continue;
    if (paragraphs.isEmpty || paragraphs.last != clean) {
      paragraphs.add(clean);
    }
  }
  // 首段常是标题/栏目残留，保留无妨；过长截断防异常页面。
  return NoticeBody(
    paragraphs: paragraphs.take(200).toList(),
    images: images.take(30).toList(),
    attachments: attachments,
  );
}

const _ua =
    'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
    'Chrome/120.0 Mobile Safari/537.36';

Future<String> _get(http.Client client, String url) async {
  final response = await client
      .get(Uri.parse(url), headers: const {'User-Agent': _ua})
      .timeout(const Duration(seconds: 8));
  if (response.statusCode != 200) {
    throw FormatException('官网返回 ${response.statusCode}');
  }
  return utf8.decode(response.bodyBytes, allowMalformed: true);
}

/// 抓取某来源通知列表（解析在 isolate，不卡 UI）。失败抛错由调用方提示。
Future<List<NoticeItem>> fetchNotices(
  NoticeSource source, {
  http.Client? client,
}) async {
  final own = client == null;
  final httpClient = client ?? http.Client();
  try {
    final html = await _get(httpClient, source.listUrl);
    return await Isolate.run(() => parseNoticeList(html, source));
  } finally {
    if (own) httpClient.close();
  }
}

Future<NoticeBody> fetchNoticeBody(String url, {http.Client? client}) async {
  final own = client == null;
  final httpClient = client ?? http.Client();
  try {
    final html = await _get(httpClient, url);
    return await Isolate.run(() => parseNoticeBody(html));
  } finally {
    if (own) httpClient.close();
  }
}
