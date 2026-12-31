import 'package:url_launcher/url_launcher.dart';
import 'dart:io';
import 'dart:isolate';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'notice_attachments.dart';
import '../../core/exams/exam_record.dart';
import '../../core/exams/workbook.dart';
import '../../core/student/student_job.dart';
import '../../core/student/student_numbers.dart';
import '../../core/ui/official_link.dart';
import '../../data/official_requests.dart';

const _native = MethodChannel('newclass/native');

/// 用系统其他应用打开附件（.doc/.xls/.pdf 等 App 内无法渲染的格式）。
/// 文件先复制到缓存目录，Android 侧经 FileProvider 发 ACTION_VIEW。
Future<bool> openAttachmentExternally(CachedAttachment cached) async {
  try {
    final cacheDir = await getTemporaryDirectory();
    final safeName = cached.ref.name.replaceAll(RegExp(r'[/\\]'), '_');
    if(Platform.isWindows){
      final ext=safeName.split('.').last.toLowerCase();
      if(!{'pdf','doc','docx','xls','xlsx','ppt','pptx','txt','jpg','png'}.contains(ext))return false;
      final dir=await cacheDir.createTemp('cuc-');
      return await launchUrl((await cached.file.copy('${dir.path}/attachment.$ext')).uri);
    }
    final target = File('${cacheDir.path}/$safeName');
    await cached.file.copy(target.path);
    final ok = await _native.invokeMethod<bool>('openFile', {
      'path': target.path,
      'mime': cached.ref.mimeType,
    });
    return ok ?? false;
  } catch (_) {
    return false;
  }
}

typedef _Parsed = ({
  List<String> paragraphs,
  List<SheetData> sheets,
  List<List<String>> slides,
  String text,
});

_Parsed _parse(String ext, List<int> bytes) => switch (ext) {
  'docx' => (
    paragraphs: parseDocx(bytes),
    sheets: const [],
    slides: const [],
    text: '',
  ),
  'xlsx' => (
    paragraphs: const [],
    sheets: parseXlsx(bytes),
    slides: const [],
    text: '',
  ),
  'pptx' => (
    paragraphs: const [],
    sheets: const [],
    slides: parsePptx(bytes),
    text: '',
  ),
  _ => (
    paragraphs: const [],
    sheets: const [],
    slides: const [],
    text: parseTextAttachment(bytes),
  ),
};

/// App 内附件查看：Word 段落、Excel 表格、PPT 分页、txt/csv 文本。
class AttachmentViewerScreen extends StatefulWidget {
  const AttachmentViewerScreen({super.key, required this.cached});
  final CachedAttachment cached;

  @override
  State<AttachmentViewerScreen> createState() => _AttachmentViewerScreenState();
}

class _AttachmentViewerScreenState extends State<AttachmentViewerScreen> {
  late final Future<_Parsed> _future = () async {
    final bytes = await widget.cached.file.readAsBytes();
    final ext = widget.cached.ref.ext;
    return Isolate.run(() => _parse(ext, bytes));
  }();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ref = widget.cached.ref;
    return Scaffold(
      appBar: AppBar(
        title: Text(ref.name, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            icon: const Icon(Icons.open_in_new_rounded),
            tooltip: '用其他应用打开',
            onPressed: () async {
              final ok = await openAttachmentExternally(widget.cached);
              if (!ok && context.mounted) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(const SnackBar(content: Text('没有可打开的应用')));
              }
            },
          ),
        ],
      ),
      body: FutureBuilder<_Parsed>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError || snapshot.data == null) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('App 内解析失败，可用其他应用打开'),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () => openAttachmentExternally(widget.cached),
                      child: const Text('用其他应用打开'),
                    ),
                  ],
                ),
              ),
            );
          }
          final data = snapshot.data!;
          if (data.sheets.isNotEmpty) {
            return _SheetsView(sheets: data.sheets);
          }
          if (data.slides.isNotEmpty) {
            return SelectionArea(
              child: ListView.builder(
                padding: const EdgeInsets.all(20),
                itemCount: data.slides.length,
                itemBuilder: (context, i) => Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '第 ${i + 1} 页',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: theme.colorScheme.outline,
                          ),
                        ),
                        const SizedBox(height: 8),
                        for (final line in data.slides[i])
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text(line),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }
          final lines = data.paragraphs.isNotEmpty
              ? data.paragraphs
              : data.text.split('\n');
          return SelectionArea(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
              itemCount: lines.length,
              itemBuilder: (context, i) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  lines[i],
                  style: theme.textTheme.bodyMedium?.copyWith(height: 1.6),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _SheetsView extends StatefulWidget {
  const _SheetsView({required this.sheets});
  final List<SheetData> sheets;

  @override
  State<_SheetsView> createState() => _SheetsViewState();
}

class _SheetsViewState extends State<_SheetsView> {
  var _index = 0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sheet = widget.sheets[_index];
    final colCount = sheet.rows.fold<int>(
      0,
      (m, r) => r.length > m ? r.length : m,
    );
    return Column(
      children: [
        if (widget.sheets.length > 1)
          SizedBox(
            height: 52,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              children: [
                for (var i = 0; i < widget.sheets.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  ChoiceChip(
                    label: Text(widget.sheets[i].name),
                    selected: _index == i,
                    onSelected: (_) => setState(() => _index = i),
                  ),
                ],
              ],
            ),
          ),
        Expanded(
          child: sheet.rows.isEmpty
              ? const Center(child: Text('这个工作表是空的'))
              : SelectionArea(
                  child: SingleChildScrollView(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        headingRowHeight: 0,
                        dataRowMinHeight: 32,
                        dataRowMaxHeight: 64,
                        columns: [
                          for (var c = 0; c < colCount; c++)
                            const DataColumn(label: SizedBox.shrink()),
                        ],
                        rows: [
                          for (final row in sheet.rows)
                            DataRow(
                              cells: [
                                for (var c = 0; c < colCount; c++)
                                  DataCell(
                                    ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxWidth: 220,
                                      ),
                                      child: Text(
                                        c < row.length ? row[c] : '',
                                        style: theme.textTheme.bodySmall,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

List<SheetData> _safeSheets(
  ({List<ExamRecord> exams, Uint8List? bytes, String ext}) input,
) {
  if (input.exams.isNotEmpty) {
    return [
      (
        name: '考试安排',
        rows: [
          ['考试时间', '课程', '考试对象', '考场', '性质', '备注'],
          for (final e in input.exams)
            [
              e.session,
              e.course,
              e.audienceLabel,
              e.room,
              e.kindLabel,
              e.notes,
            ],
        ],
      ),
    ];
  }
  if (input.ext == 'csv') {
    final text = StudentNumbers.display(parseTextAttachment(input.bytes!));
    return [
      (
        name: '文本',
        rows: text.split('\n').take(8000).map((line) => [line]).toList(),
      ),
    ];
  }
  return [
    for (final sheet in readWorkbook(input.bytes!))
      (
        name: StudentNumbers.display(sheet.name),
        rows: [
          for (final row in sheet.rows)
            row.map(StudentNumbers.display).toList(),
        ],
      ),
  ];
}

class PrivateTableViewer extends StatefulWidget {
  const PrivateTableViewer({
    super.key,
    required this.ref,
    required this.records,
  });
  final AttachmentRef ref;
  final List<ExamRecord> records;
  @override
  State<PrivateTableViewer> createState() => _PrivateTableViewerState();
}

class _PrivateTableViewerState extends State<PrivateTableViewer> {
  final _client = http.Client();
  late final OfficialRequests _requests = OfficialRequests(_client);
  late final Future<List<SheetData>> _future = _load();
  int _sheet = 0;
  Future<List<SheetData>> _load() async {
    final bytes = widget.records.isNotEmpty
        ? null
        : (await _requests.fetch(
            widget.ref.url,
            limit: maxExamFileBytes,
          )).bytes;
    return studentJob(_safeSheets, (
      exams: widget.records,
      bytes: bytes,
      ext: widget.ref.ext,
    ));
  }

  @override
  void dispose() {
    _requests.cancel();
    _client.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(StudentNumbers.display(widget.ref.name)),
      actions: [
        IconButton(
          tooltip: '查看官方原件',
          onPressed: () => openOfficialLink(context, widget.ref.url),
          icon: const Icon(Icons.open_in_new),
        ),
      ],
    ),
    body: SafeArea(
      child: FutureBuilder<List<SheetData>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Center(child: Text('未能读取表格，请核对官网原件'));
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final sheets = snapshot.data!;
          final rows = sheets[_sheet].rows;
          final columns = rows.fold<int>(
            1,
            (max, r) => r.length > max ? r.length : max,
          );
          return Column(
            children: [
              const Padding(
                padding: EdgeInsets.all(10),
                child: Text('本机脱敏预览 · 完整学号已隐藏'),
              ),
              if (sheets.length > 1)
                SizedBox(
                  height: 50,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (int i = 0; i < sheets.length; i++)
                        ChoiceChip(
                          label: Text(sheets[i].name),
                          selected: i == _sheet,
                          onSelected: (_) => setState(() => _sheet = i),
                        ),
                    ],
                  ),
                ),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: columns * 182.0,
                    child: ListView.separated(
                      key: ValueKey(_sheet),
                      itemCount: rows.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (_, index) => Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final value in rows[index])
                            SizedBox(
                              width: 182,
                              child: Padding(
                                padding: const EdgeInsets.all(10),
                                child: SelectableText(
                                  value,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}
