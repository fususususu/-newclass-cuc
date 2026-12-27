import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/features/notices/notice_seed.dart';
import 'package:newclass/features/notices/notices.dart';
import 'package:newclass/features/notices/notices_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  fetchTests();
  testWidgets('通知页更新结束后状态复位，不永远更新中', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const MaterialApp(home: NoticesScreen()));
    // 测试环境 HttpClient 返回 400，抓取应快速失败并复位。
    for (var i = 0; i < 50; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      if (find.text('立即更新').evaluate().isNotEmpty) break;
    }
    expect(find.text('立即更新'), findsOneWidget);
    expect(find.textContaining('更新中'), findsNothing);
  });
  test('通知来源配置完整且栏目 URL 已确认', () {
    expect(NoticeSources.all.map((s) => s.id), [
      'jw',
      'jfx',
      'gsx',
      'wcx',
      'wyx',
      'xj',
      'glx',
      'szb',
      'gjxy',
      'stu',
      'cxcy',
      'tsg',
      'info',
    ]);
    for (final s in NoticeSources.all) {
      expect(s.listUrl, startsWith('https://cuc.fjnu.edu.cn/'));
      expect(s.columnId, isNotEmpty, reason: s.id);
    }
    expect(NoticeSources.byId('unknown').id, 'jw');
  });

  test('列表解析：单双引号、只留本栏目、日期排序、去重', () {
    const html = '''
<ul class="news_list">
<li><span class="news_title"><a href='/glx/2026/1216/c654a46921/page.htm' target='_blank' title='转专业考核结果通知'>转专业考核结果通知</a></span><span class="news_meta">2026-12-16</span></li>
<li><a href="/glx/2026/1218/c654a46999/page.htm" title="较新的通知">较新的通知</a><span>2026-12-18</span></li>
<li><a href='/glx/2026/1216/c654a46921/page.htm' title='重复'>重复</a></li>
<li><a href='/glx/2022/0331/c416a4845/page.htm' title='其他栏目'>其他栏目</a></li>
<li><a href='/glx/2026/1201/c654a46000/page.htm'>无标题属性的通知</a></li>
</ul>''';
    final items = parseNoticeList(html, NoticeSources.byId('glx'));
    expect(items.map((e) => e.title), ['较新的通知', '转专业考核结果通知', '无标题属性的通知']);
    expect(items.first.date, DateTime(2026, 12, 18));
    // 无日期文本时用 URL 中的日期
    expect(items.last.date, DateTime(2026, 12, 1));
    expect(items.first.url, startsWith('https://cuc.fjnu.edu.cn/glx/'));
  });

  test('正文解析：段落、图片、附件，过滤图标与页脚', () {
    const html = '''
<div class="wp_articlecontent">
<div class="newstitle">考试安排表</div>
<div class='wp_articlecontent'><p>请点击附件下载。</p>
<img src="/_ueditor/themes/default/images/icon_xls.gif" />
<img src="/_upload/article/images/a.jpg" />
<a href="/_upload/article/files/x/安排表.xls"><span>安排表.xls</span></a>
<p>第二段&nbsp;内容</p></div>
</div>
<div class="wp-footer">页脚链接不应出现</div>''';
    final body = parseNoticeBody(html);
    expect(body.paragraphs, contains('请点击附件下载。'));
    expect(body.paragraphs, contains('第二段 内容'));
    expect(body.paragraphs.join(), isNot(contains('页脚')));
    expect(body.images, [
      'https://cuc.fjnu.edu.cn/_upload/article/images/a.jpg',
    ]);
    expect(body.attachments.keys, ['安排表.xls']);
  });

  test('教务部含教学公告与教学动态，12月前通知过滤', () {
    final jw = NoticeSources.byId('jw');
    expect(jw.columns.map((c) => c.name), ['教学公告', '教学动态']);
    const html = """
<a href='/jw/2026/1216/c777a1/page.htm' title='12月通知'>x</a><span>2026-12-16</span>
<a href='/jw/2026/1124/c777a2/page.htm' title='11月通知'>x</a><span>2026-11-24</span>
""";
    final items = parseNoticeList(html, jw, jw.columns.first);
    expect(items.map((e) => e.title), ['12月通知']);
    expect(items.single.columnName, '教学公告');
  });

  test('附件型正文：sudyfile 标题与页脚截断', () {
    const html = """
<div class='wp_articlecontent'><p>请点击附件</p>
<a href="/_upload/article/files/a/b.xls" sudyfile-attr="{'title':'考试安排表.xls'}"><span></span></a></div>
<!--End||Container--><footer>教育部 闽ICP备05000146号</footer>""";
    final body = parseNoticeBody(html);
    expect(body.paragraphs, contains('请点击附件'));
    expect(body.paragraphs.join(), isNot(contains('教育部')));
    expect(body.attachments.keys, ['考试安排表.xls']);
  });
}

String _listHtml(String col, String title) =>
    "<a href='/jw/2026/1216/c${col}a1/page.htm' title='$title'>x</a>"
    '<span>2026-12-16</span>';

void fetchTests() {
  test('抓取失败自动重试1次后成功，请求带浏览器头', () async {
    var calls = 0;
    Map<String, String>? seenHeaders;
    final client = MockClient((request) async {
      calls++;
      seenHeaders = request.headers;
      if (calls == 1) throw http.ClientException('boom');
      return http.Response.bytes(
        utf8.encode(_listHtml('777', '重试成功通知')),
        200,
        headers: {'set-cookie': 'sid=abc; Path=/'},
      );
    });
    final jw = NoticeSources.byId('jw');
    // 只测单栏目来源避免第二栏目干扰计数
    final single = NoticeSource(
      id: 'jw',
      name: '教务部',
      columns: [jw.columns.first],
    );
    final items = await fetchNotices(single, client: client);
    expect(calls, 2);
    expect(items.single.title, '重试成功通知');
    expect(seenHeaders?['User-Agent'], contains('Mozilla'));
    expect(seenHeaders?['Accept-Language'], contains('zh-CN'));
    expect(seenHeaders?['Referer'], 'https://cuc.fjnu.edu.cn/jw/main.htm');
  });

  test('部分来源失败保留成功来源数据并给出错误分类', () async {
    final client = MockClient((request) async {
      if (request.url.path.startsWith('/jw/')) {
        return http.Response.bytes(utf8.encode(_listHtml('777', '教务通知')), 200);
      }
      return http.Response('err', 503);
    });
    final result = await fetchAllNotices([
      NoticeSources.byId('jw'),
      NoticeSources.byId('jfx'),
    ], client: client);
    expect(result.failures, 1);
    expect(result.items.map((e) => e.title), contains('教务通知'));
    expect(result.errorSummary, contains('经济与法学系'));
    expect(result.errorSummary, contains('503'));
    expect(result.results.first.ok, isTrue);
    expect(result.results.last.ok, isFalse);
  });

  test('并发限流：同时最多3个请求', () async {
    var running = 0;
    var peak = 0;
    final client = MockClient((request) async {
      running++;
      if (running > peak) peak = running;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      running--;
      return http.Response.bytes(utf8.encode(_listHtml('777', '通知')), 200);
    });
    await fetchAllNotices(NoticeSources.all, client: client);
    expect(peak, lessThanOrEqualTo(noticeMaxConcurrent));
    expect(peak, greaterThan(1));
  });

  test('错误分类：超时/连接/HTTP', () {
    expect(
      classifyNoticeError(TimeoutException('x')).kind,
      NoticeErrorKind.timeout,
    );
    expect(
      classifyNoticeError(http.ClientException('x')).kind,
      NoticeErrorKind.connect,
    );
    expect(noticeRequestTimeout, const Duration(seconds: 12));
    expect(noticeUpdateTimeout, const Duration(seconds: 60));
    expect(utf8.decode([0xe6, 0x95, 0x99]), '教');
  });

  test('总超时到点结束并保留已更新部分，不无限等待', () async {
    final client = MockClient((request) async {
      if (request.url.path.startsWith('/jw/')) {
        return http.Response.bytes(utf8.encode(_listHtml('777', '教务通知')), 200);
      }
      // 其他来源挂死：永不返回。
      await Completer<void>().future;
      return http.Response('never', 200);
    });
    final sw = Stopwatch()..start();
    final result = await fetchAllNotices(
      [NoticeSources.byId('jw'), NoticeSources.byId('jfx')],
      client: client,
      totalTimeout: const Duration(milliseconds: 400),
    );
    sw.stop();
    expect(sw.elapsed, lessThan(const Duration(seconds: 5)));
    expect(result.timedOut, isTrue);
    expect(result.cancelled, isFalse);
    expect(result.items.map((e) => e.title), contains('教务通知'));
    expect(result.failures, 1);
    expect(result.results.last.error?.kind, NoticeErrorKind.timeout);
    expect(result.doneColumns, lessThan(result.totalColumns));
  });

  test('取消令牌立即结束更新并标记 cancelled', () async {
    final client = MockClient((request) async {
      await Completer<void>().future;
      return http.Response('never', 200);
    });
    final token = NoticeCancelToken();
    final future = fetchAllNotices(
      [NoticeSources.byId('jw')],
      client: client,
      cancelToken: token,
      totalTimeout: const Duration(seconds: 30),
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    token.cancel();
    final result = await future.timeout(const Duration(seconds: 5));
    expect(result.cancelled, isTrue);
    expect(result.timedOut, isFalse);
    expect(result.failures, 1);
    expect(result.results.single.error?.kind, NoticeErrorKind.cancelled);
  });

  test('进度回调逐栏目递增到总数', () async {
    final client = MockClient(
      (request) async =>
          http.Response.bytes(utf8.encode(_listHtml('777', '通知')), 200),
    );
    final progress = <(int, int)>[];
    final result = await fetchAllNotices(
      [NoticeSources.byId('jw'), NoticeSources.byId('jfx')],
      client: client,
      onProgress: (done, total) => progress.add((done, total)),
    );
    expect(result.totalColumns, 3);
    expect(progress.map((e) => e.$1), [1, 2, 3]);
    expect(progress.every((e) => e.$2 == 3), isTrue);
  });

  test('流式回调逐栏目到达，大响应体解码正常', () async {
    // >64KB 响应走 isolate 解码；onColumnItems 在 isolate 解析后回调，
    // 且在 fetchAllNotices 返回前逐栏目到达（前台先显示已到的）。
    final big = '<!--${'x' * 70000}-->${_listHtml('777', '大页面通知')}';
    final client = MockClient(
      (request) async => http.Response.bytes(utf8.encode(big), 200),
    );
    final streamed = <String>[];
    var callbacks = 0;
    final result = await fetchAllNotices(
      [NoticeSources.byId('jw')],
      client: client,
      onColumnItems: (source, items) {
        callbacks++;
        streamed.addAll(items.map((e) => e.title));
      },
    );
    // 教务部 2 个栏目各回调一次；样本链接只属 777 栏目，故条目 1 条。
    expect(callbacks, 2);
    expect(streamed, ['大页面通知']);
    expect(result.items.single.title, '大页面通知');
  });

  test('HTTP 错误不重试，超时才重试', () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      return http.Response('err', 503);
    });
    final single = NoticeSource(
      id: 'jfx',
      name: '经济与法学系',
      columns: [NoticeSources.byId('jfx').columns.first],
    );
    await expectLater(
      fetchNotices(single, client: client),
      throwsA(isA<NoticeFetchException>()),
    );
    expect(calls, 1);
  });
  test('真实官网列表结构解析（2026-12-21 实测样本）', () {
    const html = """
<li><span class="link">【教学公告】</span><a href='/jw/2026/1221/c777a47034/page.htm' target='_blank' title='2026-2027学年第二学期2026级大学体育网上选课通知'>2026-2027学年第二学期2026级大学体育网上选课通知</a><span>2026-12-21</span></li>
<li><span class="link">【教学公告】</span><a href='/jw/2026/1124/c777a46000/page.htm' target='_blank' title='11月旧通知'>11月旧通知</a><span>2026-11-24</span></li>
""";
    final items = parseNoticeList(html, NoticeSources.byId('jw'));
    expect(items.length, 1);
    expect(items.first.date, DateTime(2026, 12, 21));
    expect(items.first.title, contains('体育网上选课'));
  });

  test('内置种子非空且全为12月起', () {
    expect(noticeSeed, isNotEmpty);
    expect(noticeSeed.every((e) => noticeKept(e.date)), isTrue);
    expect(noticeSeed.any((e) => e.sourceId == 'jw'), isTrue);
  });

  test('https失败降级http重试', () async {
    final urls = <String>[];
    final client = MockClient((request) async {
      urls.add(request.url.toString());
      if (request.url.scheme == 'https') {
        throw http.ClientException('tls boom');
      }
      return http.Response(
        "<li><a href='/jw/2026/1221/c777a47034/page.htm' title='选课通知'>选课通知</a><span>2026-12-21</span></li>",
        200,
        headers: {'content-type': 'text/html; charset=utf-8'},
      );
    });
    final items = await fetchNotices(NoticeSources.byId('jw'), client: client);
    expect(items, isNotEmpty);
    expect(urls.any((u) => u.startsWith('http://cuc.fjnu.edu.cn')), isTrue);
  });
}
