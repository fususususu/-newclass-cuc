import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:fast_gbk/fast_gbk.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../data/foreground_network.dart';
import 'notices.dart';

/// 通知附件：后台附带下载 + App 内打开。
///
/// 官网附件多为 Word/Excel。docx/xlsx/pptx 是 zip+xml，纯 Dart
/// 解析后在 App 内渲染文本/表格。Excel 在内存解析并隐去学号，
/// 不写入此处的通用附件缓存。旧 .doc/.ppt 与 PDF 交给系统应用打开。
/// 附件缓存在 App 文档目录，更新通知后后台附带下载（只下 12 月
/// 通知的附件、单文件与总量限额、已下载跳过、失败不阻塞更新）。

/// 单个附件下载上限，超过不后台下载（点击时提示过大）。
const noticeAttachmentMaxBytes = 20 * 1024 * 1024;

/// 附件缓存总量上限，超限自动清最旧的。
const noticeAttachmentCacheMaxBytes = 200 * 1024 * 1024;

/// 一次后台预下载最多抓正文的通知数 / 最多下载的附件数，节制流量。
const noticePrefetchMaxNotices = 5;
const noticePrefetchMaxFiles = 5;

enum AttachmentKind { word, excel, ppt, pdf, text, image, archive, other }

class AttachmentRef {
  const AttachmentRef({required this.name, required this.url});
  final String name;
  final String url;

  bool get privateTable =>
      kind == AttachmentKind.excel ||
      RegExp(r'\.(?:xlsx?|csv)(?:$|\?)', caseSensitive: false).hasMatch(url);

  String get ext {
    final fromName = _extOf(name);
    return fromName.isNotEmpty ? fromName : _extOf(Uri.parse(url).path);
  }

  static String _extOf(String s) {
    final dot = s.lastIndexOf('.');
    if (dot < 0 || dot == s.length - 1) return '';
    final e = s.substring(dot + 1).toLowerCase();
    return RegExp(r'^[a-z0-9]{1,8}$').hasMatch(e) ? e : '';
  }

  AttachmentKind get kind => switch (ext) {
    'doc' || 'docx' => AttachmentKind.word,
    'xls' || 'xlsx' || 'csv' => AttachmentKind.excel,
    'ppt' || 'pptx' => AttachmentKind.ppt,
    'pdf' => AttachmentKind.pdf,
    'txt' || 'md' => AttachmentKind.text,
    'jpg' ||
    'jpeg' ||
    'png' ||
    'gif' ||
    'webp' ||
    'bmp' => AttachmentKind.image,
    'zip' || 'rar' || '7z' => AttachmentKind.archive,
    _ => AttachmentKind.other,
  };

  /// 能否在 App 内直接打开（纯 Dart 解析渲染）。
  bool get viewableInApp => switch (ext) {
    'docx' || 'xls' || 'xlsx' || 'pptx' || 'txt' || 'md' || 'csv' => true,
    _ => false,
  };

  String get mimeType => switch (ext) {
    'doc' => 'application/msword',
    'docx' =>
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'xls' => 'application/vnd.ms-excel',
    'xlsx' =>
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'ppt' => 'application/vnd.ms-powerpoint',
    'pptx' => 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'pdf' => 'application/pdf',
    'txt' || 'md' => 'text/plain',
    'csv' => 'text/csv',
    'zip' => 'application/zip',
    'rar' => 'application/x-rar-compressed',
    'jpg' || 'jpeg' => 'image/jpeg',
    'png' => 'image/png',
    'gif' => 'image/gif',
    'webp' => 'image/webp',
    _ => 'application/octet-stream',
  };
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
}

class CachedAttachment {
  const CachedAttachment({
    required this.ref,
    required this.file,
    required this.size,
    required this.downloadedAt,
  });
  final AttachmentRef ref;
  final File file;
  final int size;
  final DateTime downloadedAt;
}

class AttachmentTooLargeException implements Exception {
  const AttachmentTooLargeException(this.size);
  final int size;
  @override
  String toString() => '附件过大（${formatBytes(size)}），超过 20 MB 不下载';
}

/// 附件缓存：文档目录 notice_attachments/，文件名按 URL 哈希，
/// index.json 记录名称/大小/时间与已处理过的通知（避免重复抓正文）。
class NoticeAttachmentStore {
  NoticeAttachmentStore({Directory? root, http.Client? client})
    : _rootOverride = root,
      _clientOverride = client;

  final Directory? _rootOverride;
  final http.Client? _clientOverride;
  Directory? _root;
  Map<String, dynamic>? _index;
  bool _prefetching = false;
  bool get isPrefetching => _prefetching;

  Future<Directory> _dir() async {
    if (_root != null) return _root!;
    final base = _rootOverride ?? await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/notice_attachments');
    await dir.create(recursive: true);
    return _root = dir;
  }

  String _fileName(AttachmentRef ref) {
    final hash = sha256.convert(utf8.encode(ref.url)).toString();
    return ref.ext.isEmpty ? hash : '$hash.${ref.ext}';
  }

  Future<Map<String, dynamic>> _loadIndex() async {
    if (_index != null) return _index!;
    final dir = await _dir();
    final file = File('${dir.path}/index.json');
    try {
      if (await file.exists()) {
        return _index =
            jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      }
    } catch (_) {
      // 索引损坏重建，文件本身仍可按哈希命中。
    }
    return _index = {'files': <String, dynamic>{}, 'processed': <dynamic>[]};
  }

  Future<void> _saveIndex() async {
    final dir = await _dir();
    await File('${dir.path}/index.json').writeAsString(jsonEncode(_index));
  }

  Map<String, dynamic> get _files =>
      (_index!['files'] as Map).cast<String, dynamic>();

  /// 已缓存则返回（文件存在且非空），否则 null。
  Future<CachedAttachment?> cached(AttachmentRef ref) async {
    if (ref.privateTable) return null;
    await _loadIndex();
    final dir = await _dir();
    final file = File('${dir.path}/${_fileName(ref)}');
    if (!await file.exists()) return null;
    final size = await file.length();
    if (size == 0) return null;
    final meta = _files[ref.url] as Map<String, dynamic>?;
    return CachedAttachment(
      ref: ref,
      file: file,
      size: size,
      downloadedAt:
          DateTime.tryParse(meta?['at'] as String? ?? '') ?? DateTime(2000),
    );
  }

  Future<int> totalSize() async {
    await _loadIndex();
    var total = 0;
    for (final meta in _files.values) {
      total += (meta as Map)['size'] as int? ?? 0;
    }
    return total;
  }

  /// 下载单个附件（流式写盘，超限中止并删残文件）。已缓存直接返回。
  Future<CachedAttachment> download(
    AttachmentRef ref, {
    int maxBytes = noticeAttachmentMaxBytes,
    void Function(int received, int? total)? onProgress,
    bool saveIndex = true,
  }) async {
    if (ref.privateTable) throw const FormatException('含名单的表格仅在本机内存中打开');
    final existing = await cached(ref);
    if (existing != null) return existing;
    final dir = await _dir();
    final client = _clientOverride ?? http.Client();
    final own = _clientOverride == null;
    final tmp = File('${dir.path}/${_fileName(ref)}.part');
    try {
      final request = http.Request('GET', Uri.parse(ref.url))
        ..headers['User-Agent'] =
            'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
            'Chrome/120.0.0.0 Mobile Safari/537.36';
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw Exception('官网返回 ${response.statusCode}');
      }
      final declared = response.contentLength;
      if (declared != null && declared > maxBytes) {
        throw AttachmentTooLargeException(declared);
      }
      var received = 0;
      final sink = tmp.openWrite();
      try {
        await for (final chunk in response.stream.timeout(
          const Duration(seconds: 30),
        )) {
          received += chunk.length;
          if (received > maxBytes) {
            throw AttachmentTooLargeException(received);
          }
          sink.add(chunk);
          onProgress?.call(received, declared);
        }
      } finally {
        await sink.close();
      }
      if (received == 0) throw Exception('附件下载为空');
      final file = File('${dir.path}/${_fileName(ref)}');
      await tmp.rename(file.path);
      await _loadIndex();
      _files[ref.url] = {
        'name': ref.name,
        'size': received,
        'at': DateTime.now().toIso8601String(),
      };
      if (saveIndex) await _saveIndex();
      await _prune();
      return CachedAttachment(
        ref: ref,
        file: file,
        size: received,
        downloadedAt: DateTime.now(),
      );
    } catch (_) {
      if (await tmp.exists()) await tmp.delete();
      rethrow;
    } finally {
      if (own) client.close();
    }
  }

  /// 总量超限时删最旧的，直到回到限额内。
  Future<void> _prune() async {
    await _loadIndex();
    var total = await totalSize();
    if (total <= noticeAttachmentCacheMaxBytes) return;
    final entries = _files.entries.toList()
      ..sort(
        (a, b) => ((a.value as Map)['at'] as String? ?? '').compareTo(
          (b.value as Map)['at'] as String? ?? '',
        ),
      );
    final dir = await _dir();
    for (final entry in entries) {
      if (total <= noticeAttachmentCacheMaxBytes) break;
      final meta = entry.value as Map;
      final ref = AttachmentRef(
        name: meta['name'] as String? ?? '',
        url: entry.key,
      );
      final file = File('${dir.path}/${_fileName(ref)}');
      if (await file.exists()) await file.delete();
      total -= meta['size'] as int? ?? 0;
      _files.remove(entry.key);
    }
    await _saveIndex();
  }

  Future<void> remove(AttachmentRef ref) async {
    await _loadIndex();
    final dir = await _dir();
    final file = File('${dir.path}/${_fileName(ref)}');
    if (await file.exists()) await file.delete();
    _files.remove(ref.url);
    await _saveIndex();
  }

  /// 清空全部附件缓存（保留已处理通知记录，避免马上重新预下载）。
  Future<void> clear() async {
    await _loadIndex();
    final dir = await _dir();
    await for (final entity in dir.list()) {
      if (entity is File && !entity.path.endsWith('index.json')) {
        await entity.delete();
      }
    }
    _files.clear();
    await _saveIndex();
  }

  /// 后台预下载：抓未处理过的 12 月通知正文，下载其中附件。
  /// 失败全部吞掉不阻塞通知更新；返回新下载个数。
  Future<int> prefetch(
    List<NoticeItem> notices, {
    Future<NoticeBody> Function(String url)? fetchBody,
    bool Function()? cancelled,
  }) async {
    // 单飞：重复触发直接返回，绝不并发多份预下载抢网络（回归根因）。
    if (_prefetching) return 0;
    _prefetching = true;
    try {
      await _loadIndex();
      final processed = (_index!['processed'] as List).cast<String>().toSet();
      final todo = [
        for (final n in notices)
          if (noticeKept(n.date) && !processed.contains(n.url)) n,
      ].take(noticePrefetchMaxNotices).toList();
      if (todo.isEmpty) return 0;
      final fetch = fetchBody ?? fetchNoticeBody;
      var downloaded = 0;
      // 严格后台低优先级：单并行、每个请求前等课表同步等前台网络空闲。
      for (final notice in todo) {
        if (downloaded >= noticePrefetchMaxFiles) break;
        if (!await ForegroundNetwork.waitIdle(cancelled: cancelled)) break;
        try {
          final body = await fetch(notice.url);
          for (final entry in body.attachments.entries) {
            if (downloaded >= noticePrefetchMaxFiles) break;
            if (!await ForegroundNetwork.waitIdle(cancelled: cancelled)) {
              break;
            }
            final ref = AttachmentRef(name: entry.key, url: entry.value);
            if (ref.privateTable) continue;
            if (await cached(ref) != null) continue;
            try {
              await download(ref, saveIndex: false);
              downloaded++;
            } catch (_) {
              // 单个附件失败（过大/网络）跳过，不影响其他。
            }
          }
          processed.add(notice.url);
        } catch (_) {
          // 正文抓取失败不记已处理，下次再试。
        }
      }
      final kept = processed.toList();
      _index!['processed'] = kept.length > 500
          ? kept.sublist(kept.length - 500)
          : kept;
      await _saveIndex();
      return downloaded;
    } finally {
      _prefetching = false;
    }
  }
}

// ---------- Office 文档纯 Dart 解析（docx/xlsx/pptx = zip + XML）----------

String _xmlText(String xml) => xml
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&amp;', '&');

Map<String, String> _zipXml(List<int> bytes) {
  final archive = ZipDecoder().decodeBytes(bytes);
  return {
    for (final f in archive.files)
      if (f.isFile && f.name.endsWith('.xml'))
        f.name: utf8.decode(f.content as List<int>, allowMalformed: true),
  };
}

/// docx -> 段落列表（表格行以「 | 」连接成一行）。
List<String> parseDocx(List<int> bytes) {
  final xml = _zipXml(bytes)['word/document.xml'];
  if (xml == null) throw const FormatException('不是有效的 Word 文档');
  final paragraphs = <String>[];
  List<String> parasOf(String fragment) => [
    for (final p in fragment.split(RegExp(r'</w:p>')))
      if (RegExp(r'<w:t[^>]*>([^<]*)</w:t>')
          .allMatches(p)
          .map((m) => _xmlText(m.group(1)!))
          .join()
          .trim()
          .isNotEmpty)
        RegExp(r'<w:t[^>]*>([^<]*)</w:t>')
            .allMatches(p)
            .map((m) => _xmlText(m.group(1)!))
            .join()
            .trim(),
  ];
  // 按文档顺序：表格外段落逐段，表格逐行（单元格以「 | 」连接）。
  var cursor = 0;
  for (final tbl in RegExp(
    r'<w:tbl>.*?</w:tbl>',
    dotAll: true,
  ).allMatches(xml)) {
    paragraphs.addAll(parasOf(xml.substring(cursor, tbl.start)));
    for (final row in tbl.group(0)!.split(RegExp(r'</w:tr>'))) {
      final cells = [
        for (final cell in row.split(RegExp(r'</w:tc>')))
          if (parasOf(cell).isNotEmpty) parasOf(cell).join(' '),
      ];
      if (cells.isNotEmpty) paragraphs.add(cells.join(' | '));
    }
    cursor = tbl.end;
  }
  paragraphs.addAll(parasOf(xml.substring(cursor)));
  return paragraphs;
}

typedef SheetData = ({String name, List<List<String>> rows});

int _columnIndex(String ref) {
  var index = 0;
  for (final unit in ref.codeUnits) {
    if (unit >= 65 && unit <= 90) {
      index = index * 26 + (unit - 64);
    } else {
      break;
    }
  }
  return index - 1;
}

/// xlsx -> 各工作表行列文本（共享字符串/内联字符串/数字/布尔）。
List<SheetData> parseXlsx(List<int> bytes) {
  final parts = _zipXml(bytes);
  final shared = <String>[];
  final sst = parts['xl/sharedStrings.xml'];
  if (sst != null) {
    for (final si in sst.split(RegExp(r'</si>'))) {
      shared.add(
        RegExp(r'<t[^>]*>([^<]*)</t>')
            .allMatches(si)
            .map((m) => _xmlText(m.group(1)!))
            .join(),
      );
    }
  }
  // 工作表名与顺序：workbook.xml 的 sheet 名 + r:id 对应 rels 目标。
  final names = <String>[];
  final workbook = parts['xl/workbook.xml'] ?? '';
  for (final m in RegExp(r'<sheet[^>]*name="([^"]*)"').allMatches(workbook)) {
    names.add(_xmlText(m.group(1)!));
  }
  final sheetPaths =
      parts.keys
          .where((k) => RegExp(r'^xl/worksheets/sheet\d+\.xml$').hasMatch(k))
          .toList()
        ..sort();
  final sheets = <SheetData>[];
  for (var i = 0; i < sheetPaths.length; i++) {
    final xml = parts[sheetPaths[i]]!;
    final rows = <List<String>>[];
    for (final rowMatch in RegExp(
      r'<row[^>]*>(.*?)</row>',
      dotAll: true,
    ).allMatches(xml)) {
      final cells = <int, String>{};
      var maxCol = -1;
      for (final c in RegExp(
        r'<c\s([^>]*)>(.*?)</c>|<c\s([^>]*)/>',
        dotAll: true,
      ).allMatches(rowMatch.group(1)!)) {
        final attrs = c.group(1) ?? c.group(3) ?? '';
        final inner = c.group(2) ?? '';
        final ref = RegExp(r'r="([A-Z]+)\d+"').firstMatch(attrs)?.group(1);
        final col = ref == null ? cells.length : _columnIndex(ref);
        final type = RegExp(r't="(\w+)"').firstMatch(attrs)?.group(1);
        String value;
        if (type == 'inlineStr') {
          value = RegExp(r'<t[^>]*>([^<]*)</t>')
              .allMatches(inner)
              .map((m) => _xmlText(m.group(1)!))
              .join();
        } else {
          final v = RegExp(r'<v>([^<]*)</v>').firstMatch(inner)?.group(1);
          if (v == null) {
            value = '';
          } else if (type == 's') {
            final idx = int.tryParse(v) ?? -1;
            value = idx >= 0 && idx < shared.length ? shared[idx] : '';
          } else if (type == 'b') {
            value = v == '1' ? 'TRUE' : 'FALSE';
          } else {
            value = _xmlText(v);
            // 整数型浮点去掉 .0，表格更好读。
            final num = double.tryParse(value);
            if (num != null && num == num.roundToDouble() && num.abs() < 1e15) {
              value = num.toInt().toString();
            }
          }
        }
        cells[col] = value;
        if (col > maxCol) maxCol = col;
      }
      rows.add([for (var col = 0; col <= maxCol; col++) cells[col] ?? '']);
    }
    // 去掉尾部全空行。
    while (rows.isNotEmpty && rows.last.every((e) => e.isEmpty)) {
      rows.removeLast();
    }
    sheets.add((name: i < names.length ? names[i] : '工作表${i + 1}', rows: rows));
  }
  if (sheets.isEmpty) throw const FormatException('不是有效的 Excel 文档');
  return sheets;
}

/// pptx -> 每页幻灯片文本行。
List<List<String>> parsePptx(List<int> bytes) {
  final parts = _zipXml(bytes);
  final slidePaths =
      parts.keys
          .where((k) => RegExp(r'^ppt/slides/slide\d+\.xml$').hasMatch(k))
          .toList()
        ..sort(
          (a, b) =>
              int.parse(RegExp(r'\d+').firstMatch(a.split('/').last)!.group(0)!)
                  .compareTo(
                    int.parse(
                      RegExp(r'\d+').firstMatch(b.split('/').last)!.group(0)!,
                    ),
                  ),
        );
  if (slidePaths.isEmpty) throw const FormatException('不是有效的 PPT 文档');
  return [
    for (final path in slidePaths)
      [
        for (final p in parts[path]!.split(RegExp(r'</a:p>')))
          if (RegExp(r'<a:t>([^<]*)</a:t>')
              .allMatches(p)
              .map((m) => _xmlText(m.group(1)!))
              .join()
              .trim()
              .isNotEmpty)
            RegExp(r'<a:t>([^<]*)</a:t>')
                .allMatches(p)
                .map((m) => _xmlText(m.group(1)!))
                .join()
                .trim(),
      ],
  ];
}

/// txt/csv 文本：严格 UTF-8 失败则按 GBK 解（官网附件常见 GBK）。
String parseTextAttachment(List<int> bytes) {
  try {
    return utf8.decode(bytes);
  } catch (_) {
    return GbkCodec(allowMalformed: true).decode(bytes);
  }
}
