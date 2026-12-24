import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/course.dart';
import '../../core/models/schedule_data.dart';
import '../../core/schedule/schedule_adjustments.dart';
import '../../core/schedule/schedule_conflicts.dart';
import '../../core/schedule/schedule_lessons.dart';
import '../../core/storage/settings_store.dart';

String _date(DateTime d) =>
    '${DateFormat('yyyy.M.d').format(d)} ${ScheduleData.weekdayNames[d.weekday - 1]}';

String _summary(ScheduleAdjustment rule) =>
    rule.source == null ? '全天停课' : '按 ${_date(rule.source!)} 的课表补课';

class ScheduleAdjustmentsPage extends StatefulWidget {
  const ScheduleAdjustmentsPage(this.termKey, {super.key});
  final String termKey;

  @override
  State<ScheduleAdjustmentsPage> createState() =>
      _ScheduleAdjustmentsPageState();
}

class _ScheduleAdjustmentsPageState extends State<ScheduleAdjustmentsPage> {
  bool _saving = false;

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _change({bool makeup = false, ScheduleAdjustment? undo}) async {
    final store = context.read<SettingsStore>();
    final before = store.schedule;
    if (_saving || before == null || store.scheduleEditsKey != widget.termKey) {
      return;
    }
    final start = store.editingSemesterStart;
    final last = DateTime(
      start.year,
      start.month,
      start.day + before.maxWeek * 7 - 1,
    );
    final edits = store.edits;
    bool current() {
      if (!mounted) return false;
      if (store.schedule == before &&
          store.scheduleEditsKey == widget.termKey) {
        return true;
      }
      _message('课表已变化，请重新选择日期');
      return false;
    }

    Future<DateTime?> pick(String help, DateTime initial) => showDatePicker(
      context: context,
      helpText: help,
      firstDate: start,
      lastDate: last,
      initialDate: initial.isBefore(start) || initial.isAfter(last)
          ? start
          : initial,
    );

    final ScheduleAdjustment rule;
    if (undo != null) {
      rule = undo;
    } else {
      final target = await pick(makeup ? '选择补课日期' : '选择停课日期', DateTime.now());
      if (target == null || !current()) return;
      DateTime? source;
      if (makeup) {
        source = await pick('按哪一天的课表上课？', target);
        if (source == null || !current()) return;
        if (source == target) {
          _message('补课日期不能与来源日期相同');
          return;
        }
      }
      rule = ScheduleAdjustment(target, source: source);
      final old = edits.adjustments[target];
      if (old != null && old.source == source) {
        _message('这一天已设置相同的调休安排');
        return;
      }
    }
    if (!mounted) return;
    final next = undo == null
        ? edits.adjust(rule)
        : edits.undoAdjustment(rule.target);
    final after = store.previewEdits(next);
    final active = rule.inTerm(start, before.maxWeek);
    final week = SemesterCalendar.weekForDate(rule.target, start);
    List<Course> onDay(ScheduleData data) =>
        data
            .coursesFor(week: week, day: rule.target.weekday)
            .where((c) => !lessonCancelled(c))
            .toList()
          ..sort((a, b) => a.startSection.compareTo(b.startSection));
    final from = onDay(before), to = onDay(after);
    if (undo == null && makeup && to.isEmpty) {
      _message('来源日没有可补的课程，请重新选择');
      return;
    }
    final conflicts = newScheduleConflicts(before, after);
    final replaced = from.where(
      (a) => to.any((b) => scheduleCoursesOverlap(a, b)),
    );
    String lessons(List<Course> items) => items.isEmpty
        ? '无课'
        : items
              .map(
                (c) => [
                  c.periodLabel,
                  c.timeRange,
                  c.name,
                  c.room,
                ].where((v) => v.isNotEmpty).join(' '),
              )
              .join('\n');
    final ok = await showDialog<bool>(
      animationStyle: AnimationStyle.noAnimation,
      context: context,
      builder: (context) {
        final latest = context.watch<SettingsStore>();
        final valid =
            latest.schedule == before &&
            latest.scheduleEditsKey == widget.termKey;
        return AlertDialog(
          scrollable: true,
          title: Text(undo == null ? '调休预览' : '撤销调休？'),
          content: Text(
            !valid
                ? '课表已变化，请重新选择日期'
                : [
                    '${_date(rule.target)}\n${_summary(rule)}',
                    if (!active)
                      '此安排已超出当前学期，撤销后课表不变。'
                    else ...[
                      if (undo == null &&
                          edits.adjustments.containsKey(rule.target))
                        '这将替换当天已有的调休安排。',
                      '当前安排\n${lessons(from)}',
                      '${undo == null ? '调整后' : '撤销后'}\n${lessons(to)}',
                      if (undo == null && replaced.isNotEmpty)
                        '与原安排时间冲突，以下课程将被替换\n${replaced.map((c) => c.name).join('、')}',
                      if (conflicts.isNotEmpty)
                        '课程时间冲突\n${conflicts.join('\n')}',
                    ],
                  ].join('\n\n'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: valid ? () => Navigator.pop(context, true) : null,
              child: Text(
                undo != null
                    ? '确认撤销'
                    : conflicts.isEmpty
                    ? '确认保存'
                    : '仍然保存',
              ),
            ),
          ],
        );
      },
    );
    if (ok != true || !current()) return;
    setState(() => _saving = true);
    try {
      await store.saveEdits(next);
      if (mounted) _message(undo == null ? '已保存调休安排' : '已撤销调休');
    } catch (_) {
      if (mounted) _message('保存失败，请重新打开课表后重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<SettingsStore>();
    final valid =
        store.scheduleEditsKey == widget.termKey && store.schedule != null;
    final rules = store.edits.adjustments.values.toList()
      ..sort((a, b) => a.target.compareTo(b.target));
    return Scaffold(
      appBar: AppBar(title: const Text('调休与补课')),
      body: !valid
          ? const Center(child: Text('账号或学期已变化，请重新打开课表设置'))
          : SafeArea(
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  Text(
                    '${store.schedule!.semester} · 仅本账号本学期生效',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '停课会清空当天安排，补课会替换当天全部课程和活动。来源日按调休前的课表计算，包含本地修改。若来源日也要停课，请单独设置。',
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _saving ? null : () => _change(makeup: true),
                    child: const Text('按另一天补课'),
                  ),
                  OutlinedButton(
                    onPressed: _saving ? null : () => _change(),
                    child: const Text('按日期停课'),
                  ),
                  const Divider(height: 32),
                  if (rules.isEmpty) const Text('本学期暂无调休安排'),
                  for (final rule in rules)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(_date(rule.target)),
                      subtitle: Text(
                        [
                          _summary(rule),
                          if (!rule.inTerm(
                            store.editingSemesterStart,
                            store.maxWeek,
                          ))
                            '超出当前学期，未生效',
                        ].join('\n'),
                      ),
                      trailing: TextButton(
                        onPressed: _saving ? null : () => _change(undo: rule),
                        child: const Text('撤销'),
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}
