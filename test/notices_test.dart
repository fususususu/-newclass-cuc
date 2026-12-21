import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/features/notices/notices.dart';

void main() {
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
    expect(items.map((e) => e.title), [
      '较新的通知',
      '转专业考核结果通知',
      '无标题属性的通知',
    ]);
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
    expect(body.images, ['https://cuc.fjnu.edu.cn/_upload/article/images/a.jpg']);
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
