import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:http/http.dart' as http;

import '../../data/foreground_network.dart';
import '../../core/student/student_numbers.dart';

/// 只保留 2026 年 12 月起的通知，更早的不显示、不缓存（用户要求）。
final noticeCutoff = DateTime(2026, 12, 1);

bool noticeKept(DateTime? date) => date == null || !date.isBefore(noticeCutoff);

/// 通知栏目（一个来源可有多个栏目，如教务部教学公告+教学动态）。
class NoticeColumn {
  const NoticeColumn(this.name, this.listUrl);
  final String name;
  final String listUrl;
  String get columnId => listUrl.endsWith('/info/')
      ? '428'
      : RegExp(r'/(\d+)/list\d*\.htm$').firstMatch(listUrl)?.group(1) ?? '';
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
    NoticeSource(
      id: 'stu',
      name: '学生事务部',
      columns: [
        NoticeColumn('通知公告', 'https://cuc.fjnu.edu.cn/stu/1033/list.htm'),
      ],
    ),
    NoticeSource(
      id: 'cxcy',
      name: '创新创业学院',
      columns: [
        NoticeColumn('通知公告', 'https://cuc.fjnu.edu.cn/cxcy/989/list1.htm'),
      ],
    ),
    NoticeSource(
      id: 'tsg',
      name: '图书馆',
      columns: [
        NoticeColumn('最新公告', 'https://cuc.fjnu.edu.cn/tsg/557/list.htm'),
      ],
    ),
    NoticeSource(
      id: 'info',
      name: '网络中心',
      columns: [NoticeColumn('通知公告与服务指南', 'https://cuc.fjnu.edu.cn/info/')],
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
    return href.replaceFirst(
      'http://cuc.fjnu.edu.cn',
      'https://cuc.fjnu.edu.cn',
    );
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
  final columnPattern = source.id == 'info' && col.listUrl.endsWith('/info/')
      ? '(?:428|429)'
      : col.columnId;
  final pattern = RegExp(
    '''<a\\s[^>]*href=['"]([^'"]*?/c${columnPattern}a\\d+/page\\.htm)['"][^>]*>''',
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
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.host != 'cuc.fjnu.edu.cn' ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty) {
      continue;
    }
    var title = titleAttr.firstMatch(tag)?.group(1) ?? '';
    if (title.trim().isEmpty) {
      final rest = html.substring(match.end);
      final end = rest.indexOf('</a>');
      if (end > 0) {
        title = rest.substring(0, end).replaceAll(RegExp(r'<[^>]+>'), '');
      }
    }
    title = StudentNumbers.display(_cleanText(title));
    if (title.isEmpty || !seen.add(url)) continue;
    DateTime? date;
    final tail = html.substring(
      match.end,
      (match.end + 400).clamp(0, html.length),
    );
    final dm =
        datePattern.firstMatch(
          tail.split(RegExp(r'</li>|<a\s', caseSensitive: false)).first,
        ) ??
        urlDate.firstMatch(url);
    if (dm != null) {
      final y = int.parse(dm.group(1)!),
          m = int.parse(dm.group(2)!),
          d = int.parse(dm.group(3)!);
      date = DateTime(y, m, d);
      if (date.year != y || date.month != m || date.day != d) continue;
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
      name =
          sudyTitle.firstMatch('${m.group(1)} ${m.group(3)}')?.group(1) ?? '';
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
    'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

/// 单请求超时。官网实测每页约 1.5–2.3 秒（2026-12-21），12 秒
/// 足够慢网络；此前 20 秒+重试、12 栏目 3 并行最坏要等约 160 秒，
/// 用户以为卡死。超时/连接失败才重试一次，另有全程总闸兜底。
const noticeRequestTimeout = Duration(seconds: 12);

/// 一次更新全程总超时：到点结束并显示已更新到的部分，状态必复位。
const noticeUpdateTimeout = Duration(seconds: 60);

/// 同时最多 3 个栏目请求，避免多来源全并行压垮站点/手机网络。
const noticeMaxConcurrent = 3;

/// 更新取消令牌：点「取消」或切来源时取消正在进行的抓取。
class NoticeCancelToken {
  final _done = Completer<void>();
  bool get isCancelled => _done.isCompleted;
  Future<void> get whenCancelled => _done.future;
  void cancel() {
    if (!_done.isCompleted) _done.complete();
  }
}

enum NoticeErrorKind { timeout, connect, http, cancelled, unknown }

/// 带分类的抓取错误，提示里能看出是超时、连不上还是官网返回错误码。
class NoticeFetchException implements Exception {
  const NoticeFetchException(this.kind, this.message, {this.statusCode});
  final NoticeErrorKind kind;
  final String message;
  final int? statusCode;
  @override
  String toString() => message;
}

NoticeFetchException classifyNoticeError(Object error) {
  if (error is NoticeFetchException) return error;
  final text = error.toString();
  if (text.contains('TimeoutException')) {
    return const NoticeFetchException(NoticeErrorKind.timeout, '连接官网超时（网络太慢）');
  }
  if (text.contains('SocketException') ||
      text.contains('ClientException') ||
      text.contains('HandshakeException') ||
      text.contains('Connection')) {
    return const NoticeFetchException(NoticeErrorKind.connect, '连不上官网（检查网络）');
  }
  return NoticeFetchException(NoticeErrorKind.unknown, '更新失败：$text');
}

const _cancelledError = NoticeFetchException(
  NoticeErrorKind.cancelled,
  '已取消更新',
);

/// 简单信号量：限流并行。排队等待时被取消立即退出，不占名额。
class _Semaphore {
  _Semaphore(this.max);
  final int max;
  var _running = 0;
  final _waiters = <Completer<void>>[];

  Future<T> run<T>(
    Future<T> Function() task, {
    NoticeCancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled ?? false) throw _cancelledError;
    if (_running >= max) {
      final waiter = Completer<void>();
      _waiters.add(waiter);
      try {
        await Future.any([
          waiter.future,
          if (cancelToken != null)
            cancelToken.whenCancelled.then<void>((_) {
              throw _cancelledError;
            }),
        ]);
      } catch (_) {
        _waiters.remove(waiter);
        // 恰好被放行又取消：把名额转给下一个排队者，避免名额泄漏。
        if (waiter.isCompleted && _waiters.isNotEmpty) {
          _waiters.removeAt(0).complete();
        }
        rethrow;
      }
    }
    _running++;
    try {
      return await task();
    } finally {
      _running--;
      if (_waiters.isNotEmpty) _waiters.removeAt(0).complete();
    }
  }
}

/// 抓取上下文：全程共用一个连接（复用 TLS）、限流、Cookie 复用。
/// 实测官网不带 Cookie 也能抓，但会 Set-Cookie，带上更像正常浏览器。
class _FetchContext {
  _FetchContext(this.client, {this.cancelToken});
  final http.Client client;
  final NoticeCancelToken? cancelToken;

  /// 每栏目请求前让路手动同步的闸门（fetchAllNotices 注入；
  /// 详情页用户主动打开不设闸）。
  Future<void> Function()? gate;
  final semaphore = _Semaphore(noticeMaxConcurrent);
  final cookies = <String, String>{};

  Map<String, String> headers(String referer) => {
    'User-Agent': _ua,
    'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
    'Accept-Language': 'zh-CN,zh;q=0.9',
    'Referer': referer,
    if (cookies.isNotEmpty)
      'Cookie': cookies.entries.map((e) => '${e.key}=${e.value}').join('; '),
  };

  void captureCookies(http.Response response) {
    final raw = response.headers['set-cookie'];
    if (raw == null) return;
    for (final part in raw.split(RegExp(r',(?=[^;,]+=)'))) {
      final pair = part.split(';').first.trim();
      final eq = pair.indexOf('=');
      if (eq > 0) cookies[pair.substring(0, eq)] = pair.substring(eq + 1);
    }
  }
}

Future<String> _getOnce(_FetchContext ctx, String url, String referer) async {
  if (ctx.cancelToken?.isCancelled ?? false) throw _cancelledError;
  // 课表同步进行中时通知请求先等空闲，不抢校园网带宽拖慢同步。
  await ctx.gate?.call();
  if (ctx.cancelToken?.isCancelled ?? false) throw _cancelledError;
  final http.Response response;
  try {
    final request = ctx.client
        .get(Uri.parse(url), headers: ctx.headers(referer))
        .timeout(noticeRequestTimeout);
    response = ctx.cancelToken == null
        ? await request
        : await Future.any([
            request,
            ctx.cancelToken!.whenCancelled.then<http.Response>((_) {
              throw _cancelledError;
            }),
          ]);
  } catch (e) {
    throw classifyNoticeError(e);
  }
  ctx.captureCookies(response);
  if (response.statusCode != 200) {
    throw NoticeFetchException(
      NoticeErrorKind.http,
      '官网返回 ${response.statusCode}',
      statusCode: response.statusCode,
    );
  }
  final bytes = response.bodyBytes;
  // 大响应体（官网列表页可达数百 KB）解码放 isolate，不卡主线程帧；
  // 小响应直接解码，避免 isolate 启动开销反而更慢。
  if (bytes.length > 64 * 1024) {
    return Isolate.run(() => utf8.decode(bytes, allowMalformed: true));
  }
  return utf8.decode(bytes, allowMalformed: true);
}

/// 失败自动重试 1 次，只对超时/连接失败（HTTP 错误与取消不重试）。
/// https 连不上时降级 http 再试：官网 http 可用且 App 已放行
/// fjnu.edu.cn 明文，手机网络 TLS 握手失败时这是有效兜底。
Future<String> _get(_FetchContext ctx, String url, String referer) async {
  try {
    return await _getOnce(ctx, url, referer);
  } on NoticeFetchException catch (e) {
    if (e.kind != NoticeErrorKind.timeout &&
        e.kind != NoticeErrorKind.connect) {
      rethrow;
    }
    final delay = Future<void>.delayed(const Duration(milliseconds: 800));
    if (ctx.cancelToken != null) {
      await Future.any([
        delay,
        ctx.cancelToken!.whenCancelled.then<void>((_) {
          throw _cancelledError;
        }),
      ]);
    } else {
      await delay;
    }
    final fallback = url.startsWith('https://cuc.fjnu.edu.cn')
        ? url.replaceFirst('https://', 'http://')
        : url;
    return _getOnce(ctx, fallback, referer);
  }
}

String _refererFor(NoticeSource source) =>
    'https://cuc.fjnu.edu.cn/${source.id}/main.htm';

/// 一个来源的抓取结果：部分栏目成功也算有数据，错误单独记录。
class NoticeSourceResult {
  const NoticeSourceResult({
    required this.source,
    required this.items,
    this.error,
  });
  final NoticeSource source;
  final List<NoticeItem> items;

  /// 全部栏目都失败时的错误；部分成功为 null（数据照常显示）。
  final NoticeFetchException? error;
  bool get ok => error == null;
}

/// 独立函数跑 isolate，避免闭包捕获含 Completer 的抓取上下文导致发送失败。
/// 解析加 5 秒超时：isolate 万一不返回也不能让更新永远「更新中」。
Future<List<NoticeItem>> _parseSourceInIsolate(
  NoticeSource source,
  List<(NoticeColumn, String)> pages,
) => Isolate.run(() {
  final all = <NoticeItem>[];
  for (final (col, html) in pages) {
    all.addAll(parseNoticeList(html, source, col));
  }
  return sortNotices(all);
}).timeout(const Duration(seconds: 5));

/// 单栏目流式解析同样进 isolate：此前在主线程同步正则解析大 HTML，
/// 12 个栏目逐个完成时逐个卡帧。5 秒超时同上，失败由最终合并兜底。
Future<List<NoticeItem>> _parseColumnInIsolate(
  NoticeSource source,
  NoticeColumn column,
  String html,
) =>
    Isolate.run(() => parseNoticeList(html, source, column))
        .timeout(const Duration(seconds: 5));

typedef _ColumnOutcome = ({
  NoticeColumn column,
  String? html,
  NoticeFetchException? error,
});

/// 后台抓取一个来源的全部栏目并合并；全部栏目失败抛带分类的错误。
Future<List<NoticeItem>> fetchNotices(
  NoticeSource source, {
  http.Client? client,
  NoticeCancelToken? cancelToken,
  Duration totalTimeout = noticeUpdateTimeout,
  void Function(int done, int total)? onProgress,
}) async {
  final result = await fetchAllNotices(
    [source],
    client: client,
    cancelToken: cancelToken,
    totalTimeout: totalTimeout,
    onProgress: onProgress,
  );
  final r = result.results.single;
  if (!r.ok) throw r.error!;
  return r.items;
}

/// 后台抓取多个来源：共用连接、限流并行、部分成功保留成功来源数据。
///
/// 全程有总超时（默认 60 秒）与取消：到点/取消立即结束，返回已抓到
/// 的部分，未完成的来源记为超时/取消错误，不会无限「更新中」。
/// [onProgress] 每完成一个栏目回调一次（已完成数, 栏目总数），
/// 列表仍由调用方在全部结束后一次性刷新。
Future<
  ({
    List<NoticeItem> items,
    List<NoticeSourceResult> results,
    int failures,
    String? errorSummary,
    bool timedOut,
    bool cancelled,
    int doneColumns,
    int totalColumns,
  })
>
fetchAllNotices(
  List<NoticeSource> sources, {
  http.Client? client,
  NoticeCancelToken? cancelToken,
  Duration totalTimeout = noticeUpdateTimeout,
  void Function(int done, int total)? onProgress,

  /// 每完成一个栏目立即回调该栏目解析出的条目，前台先显示已到的，
  /// 不等全部栏目抓完（官网慢时不再长时间空白加载）。
  void Function(NoticeSource source, List<NoticeItem> items)? onColumnItems,
}) async {
  final own = client == null;
  final ctx = _FetchContext(client ?? http.Client(), cancelToken: cancelToken);
  final totalColumns = sources.fold<int>(0, (n, s) => n + s.columns.length);
  var doneColumns = 0;
  var finished = false;
  ctx.gate = () async {
    final idle = await ForegroundNetwork.waitIdle(
      cancelled: () => finished || (cancelToken?.isCancelled ?? false),
    );
    if (!idle) throw _cancelledError;
  };
  final outcomes = <String, List<_ColumnOutcome>>{
    for (final s in sources) s.id: [],
  };
  // 流式解析成功的结果留存，最终合并直接复用，不再把同一批 HTML
  // 在 isolate 里重复解析一遍。sourceId -> 栏目 URL -> 条目。
  final streamed = <String, Map<String, List<NoticeItem>>>{
    for (final s in sources) s.id: {},
  };
  try {
    final tasks = <Future<void>>[
      for (final source in sources)
        for (final col in source.columns)
          () async {
            _ColumnOutcome outcome;
            try {
              final html = await ctx.semaphore.run(
                () => _get(ctx, col.listUrl, _refererFor(source)),
                cancelToken: cancelToken,
              );
              outcome = (column: col, html: html, error: null);
            } on NoticeFetchException catch (e) {
              outcome = (column: col, html: null, error: e);
            } catch (e) {
              outcome = (
                column: col,
                html: null,
                error: classifyNoticeError(e),
              );
            }
            outcomes[source.id]!.add(outcome);
            doneColumns++;
            if (!finished) onProgress?.call(doneColumns, totalColumns);
            if (outcome.html != null && onColumnItems != null) {
              // 解析在 isolate 跑（不占网络信号量名额，多栏目并行解析），
              // 主线程只收到结果回调。await 它使回调在全部任务结束前
              // 到达；总超时/取消时 finished 已置位，迟到回调直接丢弃，
              // 最终合并仍用已完成栏目的 HTML 组装。
              try {
                final items = await _parseColumnInIsolate(
                  source,
                  outcome.column,
                  outcome.html!,
                );
                streamed[source.id]![outcome.column.listUrl] = items;
                if (!finished) onColumnItems(source, items);
              } catch (_) {
                // 流式解析失败不影响最终合并（会走 isolate 重新解析）。
              }
            }
          }(),
    ];
    var timedOut = false;
    final stop = Completer<void>();
    final timer = Timer(totalTimeout, () {
      timedOut = true;
      if (!stop.isCompleted) stop.complete();
    });
    unawaited(
      cancelToken?.whenCancelled.then((_) {
            if (!stop.isCompleted) stop.complete();
          }) ??
          Future<void>.value(),
    );
    await Future.any([Future.wait(tasks), stop.future]);
    timer.cancel();
    finished = true;
    final cancelled = cancelToken?.isCancelled ?? false;
    // 只用已完成的栏目组装结果；未完成的来源记超时/取消，部分成功照常显示。
    // 各来源解析并行，避免总超时后还逐个等 isolate（最坏 9×5 秒静默卡住）。
    final parsedBySource = <String, List<NoticeItem>?>{};
    await Future.wait([
      for (final source in sources)
        () async {
          final pages = [
            for (final o in outcomes[source.id]!)
              if (o.html != null) (o.column, o.html!),
          ];
          if (pages.isEmpty) return;
          // 流式阶段已在 isolate 解析过全部已完成栏目时直接复用，
          // 只做条目级去重排序（数百条内，主线程开销可忽略），
          // 不再重复解析 HTML；有栏目没流式解析成功才整源重解析。
          final cached = streamed[source.id]!;
          if (pages.every((p) => cached.containsKey(p.$1.listUrl))) {
            parsedBySource[source.id] = sortNotices([
              for (final p in pages) ...cached[p.$1.listUrl]!,
            ]);
            return;
          }
          try {
            parsedBySource[source.id] = await _parseSourceInIsolate(
              source,
              pages,
            );
          } catch (_) {
            parsedBySource[source.id] = null;
          }
        }(),
    ]);
    final results = <NoticeSourceResult>[];
    for (final source in sources) {
      final done = outcomes[source.id]!;
      final pages = [
        for (final o in done)
          if (o.html != null) (o.column, o.html!),
      ];
      if (pages.isNotEmpty) {
        final items = parsedBySource[source.id];
        if (items != null) {
          results.add(NoticeSourceResult(source: source, items: items));
          continue;
        } else {
          results.add(
            NoticeSourceResult(
              source: source,
              items: const [],
              error: const NoticeFetchException(
                NoticeErrorKind.unknown,
                '通知解析超时',
              ),
            ),
          );
          continue;
        }
      }
      final errors = [
        for (final o in done)
          if (o.error != null) o.error!,
      ];
      final incomplete = done.length < source.columns.length;
      results.add(
        NoticeSourceResult(
          source: source,
          items: const [],
          error: cancelled
              ? _cancelledError
              : timedOut && incomplete
              ? const NoticeFetchException(NoticeErrorKind.timeout, '更新超时')
              : errors.isNotEmpty
              ? errors.first
              : const NoticeFetchException(NoticeErrorKind.unknown, '更新失败'),
        ),
      );
    }
    final merged = sortNotices([for (final r in results) ...r.items]);
    final failed = results.where((r) => !r.ok).toList();
    return (
      items: merged,
      results: results,
      failures: failed.length,
      errorSummary: failed.isEmpty
          ? null
          : failed.map((r) => '${r.source.name}：${r.error!.message}').join('；'),
      timedOut: timedOut,
      cancelled: cancelled,
      doneColumns: doneColumns,
      totalColumns: totalColumns,
    );
  } finally {
    finished = true;
    // 关闭自有连接中止未完成的请求，避免后台继续占网络。
    if (own) ctx.client.close();
  }
}

Future<NoticeBody> fetchNoticeBody(String url, {http.Client? client}) async {
  final own = client == null;
  final ctx = _FetchContext(client ?? http.Client());
  try {
    final html = await _get(ctx, url, 'https://cuc.fjnu.edu.cn/');
    return await Isolate.run(() => parseNoticeBody(html))
        .timeout(const Duration(seconds: 10));
  } finally {
    if (own) ctx.client.close();
  }
}
