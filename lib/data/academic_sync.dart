import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/exams/academic_data.dart';
import '../core/exams/exam_ledger.dart';
import '../core/exams/exam_parser.dart';
import '../core/exams/exam_record.dart';
import '../core/exams/exam_time.dart';
import '../core/exams/workbook.dart';
import '../core/student/student_job.dart';
import '../core/student/student_numbers.dart';
import '../features/notices/notice_insights.dart';
import '../features/notices/notices.dart';
import '../features/notices/official_page.dart';
import 'official_requests.dart';

typedef AcademicUpdate = ({AcademicCatalog data, bool ok, String? warning});
final _initial = [
  NoticeItem(
    sourceId: 'jw',
    title: '关于2026-2027学年第一学期期末考试工作安排的通知',
    url: 'https://cuc.fjnu.edu.cn/jw/2026/1118/c777a46241/page.htm',
    date: DateTime(2026, 11, 18),
  ),
  NoticeItem(
    sourceId: 'jw',
    title: '2026-2027学年第一学期期末考试安排表',
    url: 'https://cuc.fjnu.edu.cn/jw/2026/1216/c777a46901/page.htm',
    date: DateTime(2026, 12, 16),
  ),
];

bool _exam(NoticeItem n) => categoryOf(n.title) == NoticeCategory.exam;
bool _excel(String path) =>
    RegExp(r'\.xlsx?(?:$|\?)', caseSensitive: false).hasMatch(path);
bool _isChange(NoticeItem n) => RegExp('变更|调整|取消|停考|更正').hasMatch(n.title);
String _articleId(NoticeItem item) => articleKey(item.url);

List<ExamRecord> _merge(
  ({List<ExamRecord> old, List<ExamRecord> rows, DateTime at, bool complete})
  job,
) => mergeExams(job.old, job.rows, complete: job.complete, checked: job.at);
List<ExamRecord> _amend(
  ({List<ExamRecord> old, List<Map<String, dynamic>> items}) job,
) {
  var rows = job.old;
  final changes = job.items.map(NoticeInfo.fromJson).toList()
    ..sort(
      (a, b) => (a.item.date ?? a.checked).compareTo(b.item.date ?? b.checked),
    );
  for (final notice in changes) {
    rows = applyExamNotice(rows, notice);
  }
  return rows;
}

List<String> _targets(({Uint8List bytes, List<int> key}) input) {
  final numbers = StudentNumbers(input.key);
  final targets = <String>{};
  for (final sheet in readWorkbook(input.bytes)) {
    if (RegExp('监考|送卷|押卷|教师').hasMatch(sheet.name)) continue;
    for (int i = 0; i < sheet.rows.length && i < 15; i++) {
      final col = sheet.rows[i].indexWhere(
        (v) =>
            RegExp(r'^(?:面向对象|选课对象|参加对象|报名对象|适用对象|调课对象|参加班级)$')
                .hasMatch(v.replaceAll(RegExp(r'\s+'), '')),
      );
      if (col < 0) continue;
      for (final row in sheet.rows.skip(i + 1)) {
        if (col >= row.length || row[col].isEmpty) continue;
        targets.add(numbers.protect(row[col]));
        if (targets.length > 100) throw const FormatException('对象过多，须阅读原表');
      }
      break;
    }
  }
  return targets.toList();
}

typedef _FileData = ({
  String hash,
  Map<String, dynamic> meta,
  List<ExamRecord> rows,
  List<String> targets,
});

/// 公共栏目复用通知队列（最多三个连接），正文与 Excel 依次处理。
/// 每轮只领取少量新文章和需要复查的在用考表。没有自动翻页/重试循环。
class AcademicSync {
  AcademicSync({
    http.Client? client,
    this.total = const Duration(seconds: 75),
    this.pageLimit = 9,
    this.requestTimeout = noticeRequestTimeout,
  }) : _given = client;
  final http.Client? _given;
  final Duration total, requestTimeout;
  final int pageLimit;
  OfficialRequests? _requests;
  NoticeCancelToken? _cancel;
  List<String> diagnostics = const [];
  void cancel() {
    _cancel?.cancel();
    _requests?.cancel();
  }

  Future<AcademicUpdate> check(
    AcademicCatalog previous,
    List<int> key, {
    required bool manual,
    List<NoticeItem>? listed,
    required DateTime now,
  }) async {
    final client = _given ?? http.Client();
    final requests = _requests = OfficialRequests(
      client,
      timeout: requestTimeout,
    );
    final token = _cancel = NoticeCancelToken();
    final timer = Timer(total, () {
      token.cancel();
      requests.cancel();
      if (_given == null) client.close();
    });
    final problems = <String>[];
    final notices = {...previous.notices};
    final resources = {...previous.resources};
    final fileData = <String, _FileData>{};
    var records = previous.exams;
    var examsChecked = previous.examsChecked;
    var changed = false, checked = false;
    try {
      List<NoticeItem> items;
      if (listed != null) {
        items = listed;
      } else {
        final batch = await fetchAllNotices(
          NoticeSources.all,
          client: client,
          cancelToken: token,
          totalTimeout: const Duration(seconds: 28),
        );
        items = batch.items;
        if (items.isNotEmpty) await _saveListCache(batch.results, now);
        if (batch.failures > 0 || items.isEmpty) problems.add('部分官方栏目未更新');
      }
      final sources = <String, NoticeItem>{
        if (listed == null)
          for (final item in _initial)
            if (!notices.containsKey(_articleId(item)) ||
                now.isBefore(DateTime(2027, 4)))
              _articleId(item): item,
        for (final item in items)
          if (officialUri(Uri.parse(item.url))) _articleId(item): item,
      };
      // 首屏之外仍然有效的来源也能复查，不用通知列表是否出现来推断取消。
      if (listed == null) {
        for (final row in records) {
          if (row.cancelled ||
              row.day == null ||
              row.day!.isBefore(now.subtract(const Duration(days: 3)))) {
            continue;
          }
          final id = articleKey(row.source);
          final info = notices[id];
          if (info != null) {
            sources.putIfAbsent(id, () => NoticeItem.fromJson(info['item']));
          }
        }
      }
      final jobs = sources.values.where((item) {
        final cached = notices[_articleId(item)];
        if (cached == null ||
            item.title != cached['item']['title'] ||
            resources[item.url]?['incomplete'] == true) {
          return true;
        }
        final at = DateTime.tryParse(resources[item.url]?['at'] ?? '');
        if (at == null) return true;
        final age = now.difference(at);
        return manual ||
            _exam(item) && age >= const Duration(hours: 6) ||
            age >= const Duration(days: 3) &&
                (item.date == null || now.difference(item.date!).inDays < 45);
      }).toList();
      int priority(NoticeItem item) {
        if (_exam(item)) {
          return item.title.contains('工作安排')
              ? 0
              : item.title.contains('考试安排表')
              ? 1
              : 2;
        }
        final extra = notices.containsKey(_articleId(item)) ? 10 : 0;
        return extra +
            switch (categoryOf(item.title)) {
              NoticeCategory.change || NoticeCategory.selection => 3,
              NoticeCategory.competition ||
              NoticeCategory.aid ||
              NoticeCategory.certification => 4,
              _ => 5,
            };
      }

      jobs.sort((a, b) {
        final order = priority(a).compareTo(priority(b));
        return order != 0
            ? order
            : (b.date ?? DateTime(0)).compareTo(a.date ?? DateTime(0));
      });

      final sessions = <String, ExamSessions>{};
      for (final n in notices.values) {
        if (n['slots'] case final Map slots) {
          sessions[n['term']] = ExamSessions({
            for (final entry in slots.entries)
              entry.key: (
                start: entry.value[0] as int,
                end: entry.value[1] as int,
              ),
          });
        }
      }
      for (final item in jobs.take(pageLimit)) {
        if (token.isCancelled) break;
        final id = _articleId(item);
        final old = notices[id];
        try {
          final page = await requests.fetch(
            item.url,
            previous: old == null ? const {} : resources[item.url] ?? const {},
          );
          final unmodified = page.bytes == null && old != null;
          final OfficialPage? parsed = unmodified
              ? null
              : await studentJob(inspectPage, (
                  item: item,
                  bytes: page.bytes!,
                  key: key,
                  now: now,
                ));
          final info = parsed?.info ?? NoticeInfo.fromJson(old!);
          final isExam = info.category == NoticeCategory.exam;
          final timeMap = parsed?.sessions;
          if (info.semester.isNotEmpty &&
              timeMap != null &&
              info.item.title.contains('工作安排')) {
            sessions[info.semester] = timeMap;
          }
          final files = info.body.attachments.entries
              .where(
                (e) =>
                    (_excel(e.value) || _excel(e.key)) &&
                    !RegExp('送卷|押卷|监考人员|申请表|报名表|汇总模板').hasMatch(e.key) &&
                    officialUri(Uri.parse(e.value)),
              )
              .toList();
          final useFiles =
              isExam ||
              {
                NoticeCategory.change,
                NoticeCategory.selection,
              }.contains(info.category);
          if (useFiles && files.length > 6) throw const FormatException('附件过多');
          final rows = <ExamRecord>[...?parsed?.rows];
          final extra = <String>[];
          final hashes = <String>[];
          if (useFiles) {
            for (final file in files) {
              final data = fileData[file.value] ??= await _file(
                requests,
                file.value,
                resources[file.value],
                info,
                records,
                key,
                sessions[info.semester],
                now,
                manual: manual || !unmodified,
              );
              resources[file.value] = data.meta;
              hashes.add(data.hash);
              rows.addAll(data.rows);
              extra.addAll(data.targets);
            }
          }
          if (token.isCancelled) break;
          final pageVersion =
              parsed?.info.version ?? old?['baseVersion'] ?? info.version;
          final details = <String, dynamic>{
            ...(unmodified ? old : info.toJson()),
            'baseVersion': pageVersion,
            'version': campusDigest([pageVersion, hashes]),
            'checked': now.toIso8601String(),
            if (timeMap != null && info.item.title.contains('工作安排'))
              'slots': {
                for (final slot in timeMap.times.entries)
                  slot.key: [slot.value.start, slot.value.end],
              },
            if (extra.isNotEmpty &&
                (old?['targetFromFile'] == true || info.target.isEmpty)) ...{
              'target': extra.toSet().join(';'),
              'targetFromFile': true,
            },
          };
          if (isExam && files.isNotEmpty && rows.isEmpty) {
            throw const FormatException('无有效考表');
          }
          if (isExam &&
              info.item.title.contains('考试安排表') &&
              files.isEmpty &&
              (parsed != null && rows.isEmpty || old == null)) {
            throw const FormatException('考表附件缺失');
          }
          if (rows.isNotEmpty &&
              (old?['version'] != details['version'] ||
                  !records.any((e) => articleKey(e.source) == id))) {
            records = await studentJob(_merge, (
              old: records,
              rows: rows,
              at: now,
              complete:
                  !_isChange(info.item) &&
                  (files.isNotEmpty || parsed!.rows.isNotEmpty),
            ));
          }
          if (isExam &&
              (files.isNotEmpty ||
                  rows.isNotEmpty && !item.title.contains('工作安排'))) {
            examsChecked = now;
          }
          notices[id] = details;
          resources[item.url] = {
            ...page.meta,
            'at': now.toIso8601String(),
            'incomplete': false,
          };
          checked = true;
          changed = true;
        } catch (e) {
          final error = e is OfficialFailure ? e.toString() : '[文章 $id] 解析未完成';
          problems.add(error);
        }
      }
      final amendments = [
        for (final entry in notices.values)
          if (entry['category'] == NoticeCategory.exam.name &&
              _isChange(NoticeItem.fromJson(entry['item'])))
            entry,
      ];
      if (changed && amendments.isNotEmpty) {
        records = await studentJob(_amend, (old: records, items: amendments));
      }
      if (token.isCancelled) problems.add('本轮检查超时');
      final data = changed
          ? AcademicCatalog(
              exams: records,
              notices: notices,
              resources: resources,
              checked: now,
              examsChecked: examsChecked,
              generation: previous.generation + 1,
            )
          : previous;
      diagnostics = [...requests.diagnostics, ...problems];
      return (
        data: data,
        ok: problems.isEmpty && (checked || jobs.isEmpty),
        warning: problems.isEmpty ? null : '${problems.first}，未更新的安排仍保留本地版本',
      );
    } finally {
      timer.cancel();
      if (_given == null) client.close();
      _requests = null;
      _cancel = null;
    }
  }

  Future<_FileData> _file(
    OfficialRequests client,
    String url,
    Map<String, dynamic>? old,
    NoticeInfo info,
    List<ExamRecord> existing,
    List<int> key,
    ExamSessions? sessions,
    DateTime now, {
    required bool manual,
  }) async {
    final exam = info.category == NoticeCategory.exam;
    final hash = old?['hash'] as String?;
    final previousRows = hash == null
        ? <ExamRecord>[]
        : existing.where((e) => e.fileVersion == hash && !e.missing).toList();
    final reusable =
        old != null &&
        hash != null &&
        (exam ? previousRows.isNotEmpty : old['targets'] != null);
    var same = false;
    if (reusable && !manual && old['etag'] == null && old['modified'] == null) {
      // 官网旧式静态附件通常采用 UUID 地址，可能没有可信 Last-Modified。
      // 自动检查只查元数据；用户主动核验或正文变化时再核对同址同大小内容。
      final check = await client.fetch(
        url,
        previous: old,
        limit: maxExamFileBytes,
        head: true,
      );
      same =
          check.meta['size'] != null &&
          check.meta['size'] == old['size'] &&
          check.meta['etag'] == null &&
          check.meta['modified'] == null;
    }
    final response = same
        ? (bytes: null as Uint8List?, meta: old!)
        : await client.fetch(
            url,
            previous: reusable ? old : const {},
            limit: maxExamFileBytes,
          );
    final digest = response.meta['hash'] as String;
    final bytes = response.bytes;
    final matches = digest == hash
        ? previousRows
        : existing.where((e) => e.fileVersion == digest && !e.missing).toList();
    List<ExamRecord> rows = const [];
    List<String> targets = const [];
    if (exam) {
      if (matches.isNotEmpty) {
        rows = [
          for (final row in matches)
            if (articleKey(row.source) == articleKey(info.item.url))
              row
            else
              row.revise({
                'url': info.item.url,
                'sourceName': info.item.title,
                'id': null,
                'history': <String>[],
              }),
        ];
      } else {
        if (bytes == null) throw const FormatException('考表未就绪');
        rows = await studentJob(parseExamBook, (
          bytes: bytes,
          source: info.item.url,
          title: info.item.title,
          checked: now,
          localKey: key,
          sessions: sessions,
        ));
      }
    } else {
      targets = bytes == null
          ? (old?['targets'] as List? ?? const []).cast<String>()
          : await studentJob(_targets, (bytes: bytes, key: key));
    }
    return (
      hash: digest,
      meta: {
        ...response.meta,
        'at': now.toIso8601String(),
        if (!exam) 'targets': targets,
      },
      rows: rows,
      targets: targets,
    );
  }
}

Map<String, String> _encodeLists(
  ({List<NoticeSourceResult> items, DateTime at}) input,
) => {
  for (final row in input.items)
    if (row.ok && row.items.isNotEmpty)
      row.source.id: jsonEncode({
        'at': input.at.toIso8601String(),
        'items': row.items.map((e) => e.toJson()).toList(),
      }),
};
Future<void> _saveListCache(
  List<NoticeSourceResult> results,
  DateTime now,
) async {
  try {
    final preferences = await SharedPreferences.getInstance();
    final encoded = await studentJob(_encodeLists, (items: results, at: now));
    for (final entry in encoded.entries) {
      final key = 'notices.cache.${entry.key}';
      if (preferences.getString(key) != entry.value) {
        await preferences.setString(key, entry.value);
      }
    }
  } catch (_) {
    // 通知列表缓存独立于考表，不影响成功处理的考表入库。
  }
}
