import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/electricity_history.dart';
import '../../core/models/schedule_data.dart';
import '../../core/storage/settings_store.dart';
import '../calendar/campus_calendar.dart' show schoolTerm;
import '../schedule/schedule_export.dart' show saveScheduleExport;
import '../tasks/task_model.dart';
import '../tasks/task_store.dart';
import 'report_data.dart';
import 'report_poster.dart';

/// Pass the effective schedule and its week-one date for an archive. This
/// branch deliberately doesn't access a live SettingsStore or TaskStore.
class SemesterReportPage extends StatelessWidget {
  const SemesterReportPage({super.key, this.schedule, this.semesterStart});
  final ScheduleData? schedule;
  final DateTime? semesterStart;

  @override
  Widget build(BuildContext context) {
    if (schedule case final archive?) {
      return _ReportView(
        key: ObjectKey(archive),
        schedule: archive,
        semesterStart: semesterStart,
        archived: true,
      );
    }
    final settings = context.watch<SettingsStore>();
    final current = settings.schedule;
    Widget message(String text) => Scaffold(
      appBar: AppBar(title: const Text('学期回顾')),
      body: Center(
        child: Padding(padding: const EdgeInsets.all(24), child: Text(text)),
      ),
    );
    if (current == null) return message('还没有课表。同步教务课表或添加课程后即可生成学期回顾。');
    final store = TaskStore.of(settings);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        if (settings.isConfigured && !store.ready) {
          unawaited(store.ensureLoaded());
          return message('正在读取作业与待办…');
        }
        final history = settings.electricityHistory;
        return _ReportView(
          key: ValueKey((store.session, current.semester)),
          schedule: current,
          semesterStart: semesterStart ?? settings.semesterStart,
          archived: false,
          tasks: store.ready && !store.failed && settings.isConfigured
              ? store.items
              : null,
          history:
              history.roomKey ==
                  ElectricityHistory.keyFor(settings.resolvedRoom)
              ? history
              : const ElectricityHistory(),
        );
      },
    );
  }
}

class _ReportView extends StatefulWidget {
  const _ReportView({
    super.key,
    required this.schedule,
    required this.semesterStart,
    required this.archived,
    this.tasks,
    this.history,
  });
  final ScheduleData schedule;
  final DateTime? semesterStart;
  final bool archived;
  final List<TaskItem>? tasks;
  final ElectricityHistory? history;

  @override
  State<_ReportView> createState() => _ReportViewState();
}

class _ReportViewState extends State<_ReportView> {
  final _poster = GlobalKey();
  bool _showNames = false, _exporting = false;

  Future<void> _export({required bool share}) async {
    if (_exporting) return;
    setState(() => _exporting = true);
    void notify(String message) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }

    try {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final boundary =
          _poster.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final size = boundary.size;
      // Bound GPU texture dimensions as well as peak RGBA memory.
      final ratio = math.min(
        1080 / size.width,
        math.min(
          4096 / size.height,
          math.sqrt(6000000 / (size.width * size.height)),
        ),
      );
      final image = await boundary.toImage(pixelRatio: ratio);
      final Uint8List bytes;
      try {
        final encoded = await image.toByteData(format: ui.ImageByteFormat.png);
        if (encoded == null) throw StateError('无法编码长图');
        bytes = Uint8List.sublistView(encoded);
      } finally {
        image.dispose();
      }
      if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
      if (share) {
        final launched = await const MethodChannel('newclass/native')
            .invokeMethod<bool>('shareSemesterReport', {'bytes': bytes});
        if (launched != true) notify('无法打开分享面板，请先保存长图。');
      } else {
        final saved = await saveScheduleExport('学期回顾.png', bytes);
        notify(saved ? '学期回顾长图已保存' : '已取消保存');
      }
    } on MissingPluginException {
      notify('当前平台暂不支持此操作。');
    } catch (_) {
      notify(share ? '分享失败，请尝试保存长图。' : '长图保存失败，请重试。');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final schedule = widget.schedule;
    final official = schoolTerm(schedule.semester);
    final data = SemesterReportData(
      schedule: schedule,
      semesterStart:
          widget.semesterStart ??
          official?.start ??
          SemesterCalendar.defaultStart(schedule.semester),
      now: DateTime.now(),
      official: official,
      tasks: widget.tasks,
      history: widget.history,
      showCourseNames: _showNames,
    );
    return Scaffold(
      appBar: AppBar(title: const Text('学期回顾')),
      body: SafeArea(
        bottom: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: SingleChildScrollView(
              child: Column(
                children: [
                  SwitchListTile(
                    title: const Text('隐藏课程名称'),
                    subtitle: const Text(
                      '预览、保存和分享使用相同内容。始终隐藏账号、教师、地点、宿舍号和个人备注。',
                    ),
                    value: !_showNames,
                    onChanged: _exporting
                        ? null
                        : (hidden) => setState(() => _showNames = !hidden),
                  ),
                  RepaintBoundary(
                    key: _poster,
                    child: ReportPoster(data, archived: widget.archived),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              if (_showNames) const Text('长图将包含课程名称，请注意隐私。'),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 12,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(
                    icon: const Icon(Icons.download_outlined),
                    label: const Text('保存长图'),
                    onPressed: _exporting ? null : () => _export(share: false),
                  ),
                  FilledButton.icon(
                    icon: const Icon(Icons.share_outlined),
                    label: const Text('分享长图'),
                    onPressed: _exporting ? null : () => _export(share: true),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
