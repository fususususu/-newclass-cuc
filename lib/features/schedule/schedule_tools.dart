import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/course.dart';
import '../../core/models/schedule_data.dart';
import '../../core/schedule/schedule_edits.dart';
import '../../core/storage/settings_store.dart';
import 'schedule_export.dart';
import 'schedule_layout.dart';

export 'schedule_layout.dart' show layoutScheduleDay, scheduleCourseColors;

part 'course_editor.dart';

enum _Tool { add, restore, picture, calendar }

class ScheduleTools extends StatefulWidget {
  const ScheduleTools({super.key, required this.week, required this.day});
  final int week;
  final int day;

  @override
  State<ScheduleTools> createState() => _ScheduleToolsState();
}

class _ScheduleToolsState extends State<ScheduleTools> {
  bool _exporting = false;

  Future<void> _select(_Tool tool) async {
    final store = context.read<SettingsStore>();
    if (tool == _Tool.add) {
      await openScheduleEditor(context, week: widget.week, day: widget.day);
      return;
    }
    if (tool == _Tool.restore) {
      final entries = store.edits
          .series(store.originalSchedule)
          .values
          .where((c) => store.edits.hidden.contains(c.editId));
      final id = await showModalBottomSheet<String>(
        sheetAnimationStyle: AnimationStyle.noAnimation,
        context: context,
        useSafeArea: true,
        builder: (context) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              const ListTile(title: Text('恢复已隐藏的课程和活动')),
              for (final c in entries)
                ListTile(
                  title: Text(c.name),
                  subtitle: Text(
                    '${ScheduleData.weekdayNames[c.day - 1]} · ${c.periodLabel} ${c.room}',
                  ),
                  trailing: const Icon(Icons.visibility_outlined),
                  onTap: () => Navigator.pop(context, c.editId),
                ),
            ],
          ),
        ),
      );
      if (id != null && mounted) await _save(context, store.edits.restore(id));
      return;
    }
    final schedule = store.schedule;
    if (schedule == null || _exporting) return;
    final start =
        store.semesterStart ?? SemesterCalendar.defaultStart(schedule.semester);
    final week = widget.week;
    final picture = tool == _Tool.picture;
    setState(() => _exporting = true);
    try {
      final bytes = picture
          ? await scheduleWeekImage(schedule, start, week)
          : scheduleCalendar(schedule, start);
      final name = picture ? '第$week周课表.png' : '学期课表.ics';
      final saved = await saveScheduleExport(name, bytes);
      if (mounted) _message(context, saved ? '已保存 $name' : '未保存文件');
    } catch (_) {
      if (mounted) _message(context, '导出失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<SettingsStore>();
    if (_exporting) {
      return const SizedBox.square(
        dimension: 48,
        child: Center(
          child: SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    return PopupMenuButton<_Tool>(
      tooltip: '课表工具',
      icon: const Icon(Icons.more_horiz_rounded),
      onSelected: _select,
      itemBuilder: (_) => [
        const PopupMenuItem(value: _Tool.add, child: Text('添加课程或活动')),
        if (store.edits.hidden.isNotEmpty &&
            store.edits
                .series(store.originalSchedule)
                .keys
                .any(store.edits.hidden.contains))
          const PopupMenuItem(value: _Tool.restore, child: Text('恢复隐藏')),
        if (store.schedule case final schedule?) ...[
          const PopupMenuDivider(),
          if (schedule.fetchedAt.millisecondsSinceEpoch != 0)
            PopupMenuItem(
              enabled: false,
              child: Text(
                '上次同步 ${DateFormat('M.d HH:mm').format(schedule.fetchedAt)}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          PopupMenuItem(
            value: _Tool.picture,
            child: Text('导出第 ${widget.week} 周图片'),
          ),
          PopupMenuItem(
            value: _Tool.calendar,
            enabled: store.schedule!.courses.isNotEmpty,
            child: const Text('导出学期日历 (.ics)'),
          ),
        ],
      ],
    );
  }
}

void _message(BuildContext context, String message) =>
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));

Future<bool> _save(BuildContext context, ScheduleEdits edits) =>
    saveScheduleEdits(context, edits);

class CourseActions extends StatelessWidget {
  const CourseActions({super.key, required this.course, required this.week});
  final Course course;
  final int week;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<SettingsStore>();
    final id = course.editId;
    final edits = store.edits;
    final local = edits.added.containsKey(id);
    final series = edits.series(store.originalSchedule)[id];
    if (series == null ||
        !(store.schedule?.courses.contains(course) ?? false)) {
      return const Text('课表已更新，请重新打开');
    }
    if (course.makeupFrom case final source?) {
      return Text(
        '按 ${source.month} 月 ${source.day} 日的课表补课。请在课表设置的“调休与补课”中修改或撤销。',
      );
    }
    Future<void> edit(bool once) async {
      final saved = await openScheduleEditor(
        context,
        week: week,
        day: once ? course.day : series.day,
        course: once ? course : series,
        series: series,
        once: once,
      );
      if (saved && context.mounted) Navigator.pop(context);
    }

    Future<void> change(ScheduleEdits value, {String? confirm}) async {
      if (confirm != null) {
        final ok = await showDialog<bool>(
          animationStyle: AnimationStyle.noAnimation,
          context: context,
          builder: (context) => AlertDialog(
            title: Text(confirm),
            content: Text('“${series.name}”的全部周次及单次调课都会受到影响。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('确定'),
              ),
            ],
          ),
        );
        if (ok != true || !context.mounted || store.edits != edits) return;
      }
      if (await _save(context, value) && context.mounted) {
        Navigator.pop(context);
      }
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        FilledButton.tonal(
          onPressed: () => edit(false),
          child: const Text('编辑全部周次'),
        ),
        OutlinedButton(
          onPressed: () => edit(true),
          child: Text(course.movedFromWeek == null ? '单次调课' : '修改本次调课'),
        ),
        if (course.movedFromWeek case final int w)
          TextButton(
            onPressed: () => change(edits.undoMove(id, w)),
            child: const Text('撤销本次调课'),
          ),
        TextButton(
          onPressed: () => change(edits.hide(id), confirm: '隐藏全部周次？可在课表工具中恢复'),
          child: const Text('隐藏'),
        ),
        if (local)
          TextButton(
            onPressed: () => change(edits.delete(id), confirm: '删除这项日程？'),
            child: Text(
              '删除',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          )
        else if (edits.modified(id))
          TextButton(
            onPressed: () => change(edits.reset(id), confirm: '恢复教务课表中的内容？'),
            child: const Text('恢复原课表'),
          ),
      ],
    );
  }
}
