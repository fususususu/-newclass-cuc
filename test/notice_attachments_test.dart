import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'dart:async';

import 'package:newclass/data/foreground_network.dart';
import 'package:newclass/features/notices/notice_attachments.dart';
import 'package:newclass/features/notices/notices.dart';

List<int> zipOf(Map<String, String> entries) {
  final archive = Archive();
  for (final e in entries.entries) {
    final bytes = utf8.encode(e.value);
    archive.addFile(ArchiveFile(e.key, bytes.length, bytes));
  }
  return ZipEncoder().encode(archive);
}

void main() {
  group('Office 解析', () {
    test('docx 段落与表格行', () {
      final bytes = zipOf({
        'word/document.xml':
            '<w:document><w:body>'
            '<w:p><w:r><w:t>期末考试安排</w:t></w:r></w:p>'
            '<w:tbl><w:tr>'
            '<w:tc><w:p><w:r><w:t>课程</w:t></w:r></w:p></w:tc>'
            '<w:tc><w:p><w:r><w:t>时间</w:t></w:r></w:p></w:tc>'
            '</w:tr></w:tbl>'
            '<w:p><w:r><w:t>请提前 &amp; 准备</w:t></w:r></w:p>'
            '</w:body></w:document>',
      });
      expect(parseDocx(bytes), ['期末考试安排', '课程 | 时间', '请提前 & 准备']);
    });

    test('xlsx 共享字符串/数字/稀疏单元格', () {
      final bytes = zipOf({
        'xl/workbook.xml': '<workbook><sheets><sheet name="选课名单" sheetId="1"/></sheets></workbook>',
        'xl/sharedStrings.xml':
            '<sst><si><t>学号</t></si><si><t>姓名</t></si><si><t>张三</t></si></sst>',
        'xl/worksheets/sheet1.xml':
            '<worksheet><sheetData>'
            '<row r="1"><c r="A1" t="s"><v>0</v></c>'
            '<c r="B1" t="s"><v>1</v></c></row>'
            '<row r="2"><c r="A2"><v>2026001</v></c>'
            '<c r="C2" t="s"><v>2</v></c></row>'
            '</sheetData></worksheet>',
      });
      final sheets = parseXlsx(bytes);
      expect(sheets.single.name, '选课名单');
      expect(sheets.single.rows, [
        ['学号', '姓名'],
        ['2026001', '', '张三'],
      ]);
    });

    test('pptx 分页文本', () {
      final bytes = zipOf({
        'ppt/slides/slide2.xml':
            '<p:sld><a:p><a:r><a:t>第二页</a:t></a:r></a:p></p:sld>',
        'ppt/slides/slide1.xml':
            '<p:sld><a:p><a:r><a:t>标题</a:t></a:r></a:p>'
            '<a:p><a:r><a:t>正文</a:t></a:r></a:p></p:sld>',
      });
      expect(parsePptx(bytes), [
        ['标题', '正文'],
        ['第二页'],
      ]);
    });

    test('格式判定与 App 内可打开范围', () {
      expect(
        const AttachmentRef(name: '安排.docx', url: 'https://x/a').viewableInApp,
        isTrue,
      );
      expect(
        const AttachmentRef(name: '名单.xlsx', url: 'https://x/a').viewableInApp,
        isTrue,
      );
      expect(
        const AttachmentRef(name: '旧表.xls', url: 'https://x/a').viewableInApp,
        isFalse,
      );
      expect(
        const AttachmentRef(name: '通知.pdf', url: 'https://x/a').kind,
        AttachmentKind.pdf,
      );
      // 名称无扩展名时从 URL 取。
      expect(
        const AttachmentRef(
          name: '附件',
          url: 'https://cuc.fjnu.edu.cn/_upload/a/b.xlsx',
        ).ext,
        'xlsx',
      );
    });
  });

  group('附件下载缓存', () {
    late Directory tmp;
    setUp(() async => tmp = await Directory.systemTemp.createTemp());
    tearDown(() async => tmp.delete(recursive: true));

    test('下载后缓存命中、跳过重复下载、清理', () async {
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        return http.Response.bytes([1, 2, 3, 4], 200);
      });
      final store = NoticeAttachmentStore(root: tmp, client: client);
      const ref = AttachmentRef(name: 'a.docx', url: 'https://x/a.docx');
      final first = await store.download(ref);
      expect(first.size, 4);
      expect(await store.cached(ref), isNotNull);
      await store.download(ref);
      expect(requests, 1, reason: '已下载应跳过');
      expect(await store.totalSize(), 4);
      await store.clear();
      expect(await store.cached(ref), isNull);
      expect(await store.totalSize(), 0);
    });

    test('超过单文件上限中止且不留残文件', () async {
      final client = MockClient(
        (request) async => http.Response.bytes(List.filled(100, 1), 200),
      );
      final store = NoticeAttachmentStore(root: tmp, client: client);
      const ref = AttachmentRef(name: 'big.zip', url: 'https://x/big.zip');
      await expectLater(
        store.download(ref, maxBytes: 10),
        throwsA(isA<AttachmentTooLargeException>()),
      );
      expect(await store.cached(ref), isNull);
    });

    test('预下载只处理未处理过的 12 月通知且失败不阻塞', () async {
      var bodyFetches = 0;
      final client = MockClient(
        (request) async => http.Response.bytes([9, 9], 200),
      );
      final store = NoticeAttachmentStore(root: tmp, client: client);
      final notices = [
        NoticeItem(
          sourceId: 'jw',
          title: '12月通知',
          url: 'https://x/n1',
          date: DateTime(2026, 12, 16),
        ),
        NoticeItem(
          sourceId: 'jw',
          title: '11月通知',
          url: 'https://x/n0',
          date: DateTime(2026, 11, 16),
        ),
      ];
      Future<NoticeBody> fetchBody(String url) async {
        bodyFetches++;
        return const NoticeBody(
          paragraphs: [],
          images: [],
          attachments: {'考试安排.docx': 'https://x/exam.docx'},
        );
      }

      expect(await store.prefetch(notices, fetchBody: fetchBody), 1);
      expect(bodyFetches, 1, reason: '11 月通知不应抓正文');
      // 再次预下载：已处理跳过，不重复抓正文/下载。
      expect(await store.prefetch(notices, fetchBody: fetchBody), 0);
      expect(bodyFetches, 1);
    });

    test('预下载单飞且课表同步时让路', () async {
      var bodyFetches = 0;
      final gate = Completer<void>();
      final client = MockClient(
        (request) async => http.Response.bytes([9, 9], 200),
      );
      final store = NoticeAttachmentStore(root: tmp, client: client);
      final notices = [
        NoticeItem(
          sourceId: 'jw',
          title: '12月通知',
          url: 'https://x/n9',
          date: DateTime(2026, 12, 16),
        ),
      ];
      Future<NoticeBody> fetchBody(String url) async {
        bodyFetches++;
        await gate.future;
        return const NoticeBody(
          paragraphs: [],
          images: [],
          attachments: {'a.docx': 'https://x/a.docx'},
        );
      }

      ForegroundNetwork.begin();
      try {
        final first = store.prefetch(notices, fetchBody: fetchBody);
        // 同步进行中预下载不发请求；并发第二次触发直接返回 0。
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(bodyFetches, 0, reason: '课表同步时预下载应让路');
        expect(await store.prefetch(notices, fetchBody: fetchBody), 0);
        ForegroundNetwork.end();
        await Future<void>.delayed(const Duration(milliseconds: 600));
        expect(bodyFetches, 1);
        gate.complete();
        expect(await first, 1);
      } finally {
        if (ForegroundNetwork.isBusy) ForegroundNetwork.end();
        if (!gate.isCompleted) gate.complete();
      }
    });
  });
}
