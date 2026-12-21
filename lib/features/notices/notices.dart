import 'dart:convert';
import 'dart:isolate';

import 'package:http/http.dart' as http;

/// 只保留 2026 年 12 月起的通知，更早的不显示、不缓存（用户要求）。
final noticeCutoff = DateTime(2026, 12, 1);

bool noticeKept(DateTime? date) =>
    date == null || !date.isBefore(noticeCutoff);

/// 通知栏目（一个来源可有多个栏目，如教务部教学公告+教学动态）。
class NoticeColumn {
  const NoticeColumn(this.name, this.listUrl);
  final String name;
  final String listUrl;
  String get columnId =>
      RegExp(r'/(\d+)/list\.htm$').firstMatch(listUrl)?.group(1) ?? '';
}

/// 协和官网通知来源（教务部 + 各系子站通知栏目）。
/// 栏目于 2026-12-21 实测各子站 main.htm 导航确认：教务部含教学公告
/// (777)+教学动态(783)，信息技术系含通知公告(711)+公示公告(693)，
/// 管理学系含通知公告(654)+信息公示(647)，其余各系一个通知栏目。
class NoticeSource {
  const NoticeSource({
    required this.id,
    required this.name,
    required this.columns,
  });

  final String id;
  final String name;
  final List<NoticeColumn> columns;

  String get columnName => columns.map((c) => c.name).join(' · ');
  String get listUrl => columns.first.listUrl;
  String get columnId => columns.first.columnId;
}

abstract final class NoticeSources {
  static const all = <NoticeSource>[
    NoticeSource(
      id: 'jw',
      name: '教务部',
      columns: [
        NoticeColumn('教学公告', 'https://cuc.fjnu.edu.cn/jw/777/list.htm'),
        NoticeColumn('教学动态', 'https://cuc.fjnu.edu.cn/jw/783/list.htm'),
      ],
    ),
    NoticeSource(
      id: 'jfx',
      name: '经济与法学系',
      columns: [
        NoticeColumn('通知公告', 'https://cuc.fjnu.edu.cn/jfx/415/list.htm'),
      ],
    ),
    NoticeSource(
      id: 'gsx',
      name: '国际商学系',
      columns: [
        NoticeColumn('信息通知', 'https://cuc.fjnu.edu.cn/gsx/1047/list.htm'),
      ],
    ),
    NoticeSource(
      id: 'wcx',
      name: '文化产业系',
      columns: [
        NoticeColumn('通知公告', 'https://cuc.fjnu.edu.cn/wcx/348/list.htm'),
      ],
    ),
    // 外语系子站无「通知公告」栏目，通知类内容在「公开公示」。
    NoticeSource(
      id: 'wyx',
      name: '外语系',
      columns: [
        NoticeColumn('公开公示', 'https://cuc.fjnu.edu.cn/wyx/851/list.htm'),
      ],
    ),
    // 子站标题已更名为智能工程与先进技术学院（信息技术系）。
    NoticeSource(
      id: 'xj',
      name: '信息技术系',
      columns: [
        NoticeColumn('通知公告', 'https://cuc.fjnu.edu.cn/xj/711/list.htm'),
        NoticeColumn('公示公告', 'https://cuc.fjnu.edu.cn/xj/693/list.htm'),
      ],
    ),
    NoticeSource(
      id: 'glx',
      name: '管理学系',
      columns: [
        NoticeColumn('通知公告', 'https://cuc.fjnu.edu.cn/glx/654/list.htm'),
        NoticeColumn('信息公示', 'https://cuc.fjnu.edu.cn/glx/647/list.htm'),
      ],
    ),
    // 思政部子站标题已更名为马克思主义学院。
    NoticeSource(
      id: 'szb',
      name: '马克思主义学院',
      columns: [
        NoticeColumn('通知公告', 'https://cuc.fjnu.edu.cn/szb/152/list.htm'),
      ],
    ),
    NoticeSource(
      id: 'gjxy',
      name: '国际教育学院',
      columns: [
        NoticeColumn('通知公告', 'https://cuc.fjnu.edu.cn/gjxy/723/list.htm'),
      ],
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
    this.columnName = '',
    this.date,
  });

  final String sourceId;
  final String title;
  final String url;
  final String columnName;
  final DateTime? date;

  String get id => url;

  Map<String, Object?> toJson() => {
    'sourceId': sourceId,
    'title': title,
    'url': url,
    'columnName': columnName,
    'date': date?.toIso8601String(),
  };

  factory NoticeItem.fromJson(Map<String, dynamic> json) => NoticeItem(
    sourceId: json['sourceId'] as String? ?? 'jw',
    title: json['title'] as String? ?? '',
    url: json['url'] as String? ?? '',
    columnName: json['columnName'] as String? ?? '',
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
    .replaceAll('&#39;', "'")
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// 解析某栏目列表页：只保留本栏目、12 月起的通知，最新在前。
List<NoticeItem> parseNoticeList(
  String html,
  NoticeSource source, [
  NoticeColumn? column,
]) {
  final col = column ?? source.columns.first;
  final pattern = RegExp(
    '''<a\\s[^>]*href=['"]([^'"]*?/c${col.columnId}a\\d+/page\\.htm)['"][^>]*>''',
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
    if (!noticeKept(date)) continue;
    items.add(
      NoticeItem(
        sourceId: source.id,
        title: title,
        url: url,
        columnName: col.name,
        date: date,
      ),
    );
  }
  return sortNotices(items);
}

/// 合并多栏目/多来源：去重、过滤 12 月前、最新在前（纯函数，可在 isolate 跑）。
List<NoticeItem> sortNotices(List<NoticeItem> items) {
  final seen = <String>{};
  final kept = [
    for (final e in items)
      if (noticeKept(e.date) && seen.add(e.url)) e,
  ];
  kept.sort((a, b) {
    final da = a.date, db = b.date;
    if (da == null && db == null) return 0;
    if (da == null) return 1;
    if (db == null) return -1;
    return db.compareTo(da);
  });
  return kept;
}

class NoticeBody {
  const NoticeBody({
    required this.paragraphs,
    required this.images,
    required this.attachments,
    this.links = const {},
  });
  final List<String> paragraphs;
  final List<String> images;

  /// 附件名 -> URL（官网 _upload 文件）。
  final Map<String, String> attachments;

  /// 正文中的外链（跳转型通知）：文字 -> URL。
  final Map<String, String> links;

  bool get isEmpty =>
      paragraphs.isEmpty && images.isEmpty && attachments.isEmpty;
}

/// 解析通知正文页。兼容苏迪变体：wp_articlecontent 正文区、附件型
/// （「请点击附件」+ sudyfile-attr 标题）、图片型、跳转外链型；
/// 页脚/友情链接一律截断不进正文。
NoticeBody parseNoticeBody(String html) {
  var scope = html;
  final marker = html.lastIndexOf('wp_articlecontent');
  if (marker >= 0) {
    final tagEnd = html.indexOf('>', marker);
    scope = html.substring(tagEnd >= 0 ? tagEnd + 1 : marker);
  }
  for (final cut in [
    'End||Container',
    'Start||Footer',
    'wp-footer',
    'foot-link',
    '友情链接',
  ]) {
    final i = scope.indexOf(cut);
    if (i > 0) scope = scope.substring(0, i);
  }
  final images = <String>[];
  for (final m in RegExp(
    r'''<img[^>]+src=['"]([^'"]+)['"]''',
  ).allMatches(scope)) {
    final src = m.group(1)!;
    if (src.contains('icon_') ||
        src.contains('/themes/') ||
        src.contains('_ueditor/')) {
      continue;
    }
    final url = _absUrl(src);
    if (!images.contains(url)) images.add(url);
  }
  final attachments = <String, String>{};
  final links = <String, String>{};
  final sudyTitle = RegExp(r"""sudyfile-attr=["']\{'title':'([^']+)'\}""");
  for (final m in RegExp(
    r'''<a\s([^>]*)href=['"]([^'"]+)['"]([^>]*)>(.*?)</a>''',
    dotAll: true,
  ).allMatches(scope)) {
    final href = m.group(2)!;
    var name = _cleanText(m.group(4)!.replaceAll(RegExp(r'<[^>]+>'), ''));
    if (name.isEmpty) {
      name = sudyTitle.firstMatch('${m.group(1)} ${m.group(3)}')?.group(1) ??
          '';
    }
    if (name.isEmpty) continue;
    final isFile =
        href.contains('_upload/article') ||
        RegExp(
          r'\.(pdf|docx?|xlsx?|pptx?|zip|rar|txt)(\?|$)',
          caseSensitive: false,
        ).hasMatch(href);
    if (isFile) {
      attachments[name] = _absUrl(href);
    } else if (href.startsWith('http') &&
        !href.contains('cuc.fjnu.edu.cn') &&
        name.length <= 40) {
      links[name] = href;
    }
  }
  scope = scope.replaceAll(RegExp(r'<[^>]*$'), '');
  final text = scope
      .replaceAll(RegExp(r'<script.*?</script>', dotAll: true), ' ')
      .replaceAll(RegExp(r'<style.*?</style>', dotAll: true), ' ')
      .replaceAll(RegExp(r'</(p|div|li|tr|h\d)>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]+>'), ' ');
  const junk = {'教育部', '省教育厅', '中国MOOC平台', '超星学银在线'};
  final paragraphs = <String>[];
  for (final line in text.split('\n')) {
    final clean = _cleanText(line);
    if (clean.isEmpty || clean == 'wp_articlecontent' || junk.contains(clean)) {
      continue;
    }
    if (clean.startsWith('©') || clean.contains('闽ICP备')) continue;
    if (paragraphs.isEmpty || paragraphs.last != clean) {
      paragraphs.add(clean);
    }
  }
  return NoticeBody(
    paragraphs: paragraphs.take(200).toList(),
    images: images.take(30).toList(),
    attachments: attachments,
    links: links,
  );
}

const _ua =
    'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
    'Chrome/120.0 Mobile Safari/537.36';

Future<String> _get(http.Client client, String url) async {
  final response = await client
      .get(Uri.parse(url), headers: const {'User-Agent': _ua})
      .timeout(const Duration(seconds: 10));
  if (response.statusCode != 200) {
    throw FormatException('官网返回 ${response.statusCode}');
  }
  return utf8.decode(response.bodyBytes, allowMalformed: true);
}

/// 后台抓取一个来源的全部栏目并合并（抓取并行、解析在 isolate）。
/// 全部栏目都失败才抛错；部分失败返回已抓到的。
Future<List<NoticeItem>> fetchNotices(
  NoticeSource source, {
  http.Client? client,
}) async {
  final own = client == null;
  final httpClient = client ?? http.Client();
  try {
    final pages = await Future.wait(
      source.columns.map((col) async {
        try {
          return (col, await _get(httpClient, col.listUrl));
        } catch (_) {
          return (col, null);
        }
      }),
    );
    if (pages.every((p) => p.$2 == null)) {
      throw const FormatException('官网暂时打不开');
    }
    return await Isolate.run(() {
      final all = <NoticeItem>[];
      for (final (col, html) in pages) {
        if (html != null) all.addAll(parseNoticeList(html, source, col));
      }
      return sortNotices(all);
    });
  } finally {
    if (own) httpClient.close();
  }
}

/// 后台抓取多个来源并一次性合并（前台只等最终结果，不逐条刷新）。
Future<({List<NoticeItem> items, int failures})> fetchAllNotices(
  List<NoticeSource> sources,
) async {
  final results = await Future.wait(
    sources.map((s) async {
      try {
        return (await fetchNotices(s), false);
      } catch (_) {
        return (const <NoticeItem>[], true);
      }
    }),
  );
  final merged = await Isolate.run(
    () => sortNotices([for (final r in results) ...r.$1]),
  );
  return (
    items: merged,
    failures: results.where((r) => r.$2).length,
  );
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
