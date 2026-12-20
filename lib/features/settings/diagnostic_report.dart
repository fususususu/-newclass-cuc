import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/background/background_diagnostics.dart';
import '../schedule/schedule_export.dart' show saveScheduleExport;

const _fileName = 'newclass-diagnostics.txt';
bool get _mobile =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

// Only project fixed codes, booleans and minute-resolution local times. Never
// format the source map, preferences, exception messages or a device identity.
String diagnosticReport({
  required DateTime checked,
  required RefreshDiagnostics? local,
  required Map<String, dynamic> system,
}) {
  final format = DateFormat('yyyy-MM-dd HH:mm', 'en_US');
  String time(DateTime? value) =>
      value == null || value.year < 2000 || value.year > 2100
      ? 'unknown'
      : format.format(value.toLocal());
  String flag(String key) => switch (system[key]) {
    true => 'on',
    false => 'off',
    _ => 'unknown',
  };
  String code(String key, Set<String> allowed) =>
      allowed.where((value) => value == system[key]).firstOrNull ?? 'unknown';
  final work = code('workState', const {
    'ENQUEUED',
    'RUNNING',
    'BLOCKED',
    'INACTIVE',
  });
  final next = system['nextAt'];
  final lines = <String>[
    'newclass 诊断报告',
    '检测时间（本地） ${time(checked)}',
    '系统调度 $work',
    if (work == 'ENQUEUED')
      '预计执行 ${time(next is int && next > 0 && next <= 8640000000000000 ? DateTime.fromMillisecondsSinceEpoch(next) : null)}',
    if (system.containsKey('lastResult'))
      '后台任务 ${code('lastResult', const {'success', 'expired', 'unavailable', 'failed'})}',
    for (final item in const {
      'powerSaver': '省电模式',
      'restricted': '后台限制',
      'exempt': '电池优化豁免',
      'backgroundRefresh': '后台刷新',
    }.entries)
      if (system.containsKey(item.key)) '${item.value} ${flag(item.key)}',
    '最近教务同步 ${time(local?.syncedAt)}',
    '最近电量查询 ${time(local?.queriedAt)}',
    '最近电量变化 ${time(local?.changedAt)}',
  ];
  void record(String title, RefreshRecord? record) {
    lines.addAll([
      '',
      title,
      '检查 ${time(record?.checked)} ${record?.outcome?.name ?? 'unknown'}',
      '尝试 ${time(record?.attempt)} ${record?.attemptOutcome?.name ?? 'unknown'}',
      '成功 ${time(record?.success)}',
    ]);
  }

  record('后台课表同步', local?.schedule);
  record('后台电量查询', local?.power);
  return lines.join('\n');
}

Future<T?> _read<T>(Future<T?> Function() action) async {
  try {
    return await action().timeout(const Duration(seconds: 5));
  } catch (_) {
    return null;
  }
}

class DiagnosticReportPage extends StatefulWidget {
  const DiagnosticReportPage({super.key});

  @override
  State<DiagnosticReportPage> createState() => _DiagnosticReportPageState();
}

class _DiagnosticReportPageState extends State<DiagnosticReportPage> {
  String? _preview;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final (local, system) = await (
      _read(RefreshDiagnostics.read),
      _read(
        () async => _mobile
            ? const MethodChannel('newclass/native')
                  .invokeMapMethod<String, dynamic>('backgroundDiagnostics')
            : null,
      ),
    ).wait;
    if (!mounted) return;
    setState(() {
      _preview = diagnosticReport(
        checked: DateTime.now(),
        local: local,
        system: system ?? const {},
      );
    });
  }

  Future<void> _output({required bool copy}) async {
    final text = _preview;
    if (_busy || text == null) return;
    setState(() => _busy = true);
    String message;
    try {
      if (copy) {
        await Clipboard.setData(ClipboardData(text: text));
        message = '已复制诊断报告';
      } else {
        final saved = await saveScheduleExport(_fileName, utf8.encode(text));
        message = saved ? '已导出诊断报告' : '已取消导出';
      }
    } catch (_) {
      message = copy ? '复制失败，请重试' : '导出失败，请重试';
    }
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('诊断报告')),
    body: SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text('仅包含本机状态码和时间，不含账号、房间、课程或异常原文。请先核对预览，报告不会自动发送。'),
              const SizedBox(height: 12),
              if (_preview == null)
                const LinearProgressIndicator()
              else ...[
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(_preview!),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _busy ? null : () => _output(copy: true),
                      icon: const Icon(Icons.copy),
                      label: const Text('复制报告'),
                    ),
                    if (_mobile)
                      OutlinedButton.icon(
                        onPressed: _busy ? null : () => _output(copy: false),
                        icon: const Icon(Icons.save_alt),
                        label: const Text('导出 TXT'),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}
