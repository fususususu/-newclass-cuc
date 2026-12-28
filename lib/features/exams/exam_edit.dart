import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/exams/exam_record.dart';
import '../../core/exams/exam_time.dart';
import '../../core/student/student_numbers.dart';
import 'academic_store.dart';

Future<bool> saveExamAction(
  BuildContext context,
  Future<void> Function() change, {
  bool close = false,
}) async {
  try {
    await change();
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('未能保存，请检查当前账号与最新安排')));
    }
    return false;
  }
  if (context.mounted && close) Navigator.pop(context);
  return true;
}

Future<void> editExam(BuildContext context, {PersonalExam? item}) async {
  final store = context.read<AcademicStore>();
  final owner = store.session;
  final record = await Navigator.push<ExamRecord>(
    context,
    MaterialPageRoute(
      builder: (_) => _EditExam(initial: item?.record, owner: owner),
    ),
  );
  if (record == null || !context.mounted) return;
  await saveExamAction(
    context,
    () => item == null || item.original.manual
        ? store.saveManual(owner, record)
        : store.changeExam(owner, item, {
            'edit': record.toJson(),
            'include': true,
            'hidden': false,
          }),
  );
}

class _EditExam extends StatefulWidget {
  const _EditExam({this.initial, required this.owner});
  final AcademicSession owner;
  final ExamRecord? initial;

  @override
  State<_EditExam> createState() => _EditExamState();
}

class _EditExamState extends State<_EditExam> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.initial?.course);
  late final _room = TextEditingController(text: widget.initial?.room);
  late final _seat = TextEditingController(text: widget.initial?.seat);
  late final _notes = TextEditingController(text: widget.initial?.notes);
  late DateTime? _date = widget.initial?.day;
  late int? _start = widget.initial?.time?.start;
  late int? _end = widget.initial?.time?.end;
  late ExamKind _kind = widget.initial?.kind ?? ExamKind.normal;
  String? _error;

  @override
  void dispose() {
    for (final c in [_name, _room, _seat, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pickDate() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _date ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100, 12, 31),
    );
    if (date != null && mounted) setState(() => _date = date);
  }

  Future<void> _pickTime(bool start) async {
    final current = (start ? _start : _end);
    final picked = await showTimePicker(
      context: context,
      initialTime: current == null
          ? TimeOfDay.now()
          : TimeOfDay(hour: current ~/ 60, minute: current % 60),
    );
    if (picked != null && mounted) {
      setState(() {
        final minutes = picked.hour * 60 + picked.minute;
        if (start) {
          _start = minutes;
        } else {
          _end = minutes;
        }
      });
    }
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    if (_date == null || _start == null || _end == null || _end! <= _start!) {
      setState(() => _error = '请选择考试日期和起止时间，结束时间须晚于开考时间');
      return;
    }
    final current = widget.initial;
    final now = DateTime.now();
    String clean(TextEditingController c) =>
        StudentNumbers.display(c.text.trim());
    Navigator.pop(
      context,
      ExamRecord(
        uid: current?.id ?? 'manual-${now.microsecondsSinceEpoch}',
        course: clean(_name),
        term: current?.term ?? '手动安排',
        kind: _kind,
        day: _date,
        time: (start: _start!, end: _end!),
        room: clean(_room),
        audience: current?.audience ?? '本人',
        grade: current?.grade ?? '',
        source: current?.source ?? '',
        sourceName: current?.sourceName ?? '',
        notes: clean(_notes),
        seat: clean(_seat),
        updated: now,
        session: current?.session ?? '',
        manual: current?.manual ?? true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final owner = context.select<AcademicStore, AcademicSession>(
      (s) => s.session,
    );
    if (owner != widget.owner) {
      return const Scaffold(body: Center(child: Text('账号已切换，请返回考试中心')));
    }
    return Scaffold(
      appBar: AppBar(title: Text(widget.initial == null ? '添加考试' : '修改个人安排')),
      body: SafeArea(
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 30),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.initial?.manual == false)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: Text('只更改本机日程，官方原文和变更记录会保留。'),
                  ),
                TextFormField(
                  controller: _name,
                  maxLength: 100,
                  decoration: const InputDecoration(
                    labelText: '课程全称',
                    border: OutlineInputBorder(),
                  ),
                  validator: (v) => (v ?? '').trim().isEmpty ? '请输入课程名称' : null,
                ),
                DropdownButtonFormField<ExamKind>(
                  initialValue: _kind,
                  decoration: const InputDecoration(
                    labelText: '考试性质',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final k in ExamKind.values)
                      DropdownMenuItem(value: k, child: Text(k.label)),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _kind = v);
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.event_outlined),
                  title: Text(_date == null ? '选择日期' : examDateLabel(_date!)),
                  onTap: _pickDate,
                ),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => _pickTime(true),
                        child: Text(
                          _start == null ? '开考时间' : examClockLabel(_start!),
                        ),
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 12),
                      child: Text('至'),
                    ),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => _pickTime(false),
                        child: Text(
                          _end == null ? '结束时间' : examClockLabel(_end!),
                        ),
                      ),
                    ),
                  ],
                ),
                if (_error != null)
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                const SizedBox(height: 20),
                TextFormField(
                  controller: _room,
                  maxLength: 80,
                  decoration: const InputDecoration(
                    labelText: '考试地点',
                    hintText: '不确定可留空',
                    border: OutlineInputBorder(),
                  ),
                ),
                TextFormField(
                  controller: _seat,
                  maxLength: 16,
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(
                      RegExp(r'[A-Za-z0-9\-座号排]'),
                    ),
                  ],
                  decoration: const InputDecoration(
                    labelText: '本人座位号（可选）',
                    border: OutlineInputBorder(),
                  ),
                ),
                TextFormField(
                  controller: _notes,
                  minLines: 2,
                  maxLines: 5,
                  maxLength: 500,
                  decoration: const InputDecoration(
                    labelText: '备注',
                    border: OutlineInputBorder(),
                  ),
                ),
                FilledButton.icon(
                  onPressed: _save,
                  icon: const Icon(Icons.check),
                  label: const Text('保存考试'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
