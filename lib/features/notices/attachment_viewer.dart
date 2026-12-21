import 'dart:io';
import 'dart:isolate';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'notice_attachments.dart';

const _native = MethodChannel('newclass/native');

/// 用系统其他应用打开附件（.doc/.xls/.pdf 等 App 内无法渲染的格式）。
/// 文件先复制到缓存目录，Android 侧经 FileProvider 发 ACTION_VIEW。
Future<bool> openAttachmentExternally(CachedAttachment cached) async {
  try {
    final cacheDir = await getTemporaryDirectory();
    final safeName = cached.ref.name.replaceAll(RegExp(r'[/\\]'), '_');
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
