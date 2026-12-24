part of 'schedule_tools.dart';

Future<bool> saveScheduleEdits(
  BuildContext context,
  ScheduleEdits edits, {
  String? move,
  String? adjustmentWarning,
}) async {
  final store = context.read<SettingsStore>();
  final before = store.edits;
  final conflicts = store.conflictsFor(edits);
  final confirmMove = conflicts.isEmpty && move != null;
  if (move != null || adjustmentWarning != null || conflicts.isNotEmpty) {
    final confirmed = await showDialog<bool>(
      animationStyle: AnimationStyle.noAnimation,
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          confirmMove
              ? '确认单次调课？'
              : conflicts.isEmpty
              ? '所选日期已有调休'
              : '课程时间冲突',
        ),
        scrollable: true,
        content: Text(
          [
            ?move,
            ?adjustmentWarning,
            ...conflicts,
            if (conflicts.isNotEmpty) '仍要保留重叠的课程吗？',
          ].join('\n\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(confirmMove ? '确认调课' : '仍然保存'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return false;
  }
  try {
    if (before != store.edits) throw StateError('课表已变化');
    await store.saveEdits(edits);
    return true;
  } catch (_) {
    if (context.mounted) _message(context, '保存失败，请重新打开课表后重试');
    return false;
  }
}

Future<bool> openScheduleEditor(
  BuildContext context, {
  required int week,
  required int day,
  ScheduleSlot? slot,
  Course? course,
  Course? series,
  bool once = false,
}) async {
  final store = context.read<SettingsStore>();
  final initial = store.schedule == null
      ? SemesterCalendar.weekForDate(
          DateTime.now(),
          store.editingSemesterStart,
        ).clamp(1, store.maxWeek)
      : week;
  return await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => _CourseEditor(
            week: initial,
            day: day,
            slot: slot,
            course: course,
            series: series,
            once: once,
          ),
        ),
      ) ??
      false;
}

class _CourseEditor extends StatefulWidget {
  const _CourseEditor({
    required this.week,
    required this.day,
    required this.slot,
    required this.course,
    required this.series,
    required this.once,
  });
  final int week;
  final int day;
  final ScheduleSlot? slot;
  final Course? course;
  final Course? series;
  final bool once;
  @override
  State<_CourseEditor> createState() => _CourseEditorState();
}

class _CourseEditorState extends State<_CourseEditor> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _time = TextEditingController();
  late final SettingsStore _store;
  late final ScheduleData? _snapshot;
  late final String _account;
  late final List<ScheduleSlot> _slots;
  late final List<int> _sections;
  late final Set<int> _weeks;
  late int _day, _first, _last;
  late String _room, _teacher, _note;
  int? _color;
  bool _saving = false;
  bool _weekly = false;

  @override
  void initState() {
    super.initState();
    _store = context.read<SettingsStore>();
    _snapshot = _store.schedule;
    _account = _store.account;
    final course = widget.course;
    final slots = _store.schedulePreferences.slotsFor(_store.originalSchedule);
    _slots = slots.isEmpty ? ScheduleSlot.fallback : slots;
    _sections = {
      for (final s in _slots) ...s.sections,
      ...?course?.sections,
    }.toList()..sort();
    if (_sections.isEmpty) _sections.addAll(List.generate(10, (i) => i + 1));
    final initial =
        course?.sections ?? widget.slot?.sections ?? _slots.first.sections;
    _first = initial.firstOrNull ?? _sections.first;
    _last = initial.lastOrNull ?? _first;
    _name.text = course?.name ?? '';
    _room = course?.room ?? '';
    _teacher = course?.teacher ?? '';
    _note = course?.note ?? '';
    _time.text = course == null
        ? ScheduleSlot.rangeFor(_slots, initial)
        : _store.schedulePreferences
              .effectiveCourse(course, _store.originalSchedule)
              .timeRange;
    _color = course?.colorValue;
    _day = widget.day;
    _weekly = !widget.once && course != null && course.weeks.isEmpty;
    _weeks = widget.once || course == null
        ? {widget.week}
        : _weekly
        ? {for (int i = 1; i <= _store.maxWeek; i++) i}
        : course.weeks.toSet();
  }

  @override
  void dispose() {
    _name.dispose();
    _time.dispose();
    super.dispose();
  }

  List<int> get _period => [for (var i = _first; i <= _last; i++) i];

  Widget _sectionPicker(bool first) => DropdownButtonFormField<int>(
    key: ValueKey((first, _first, _last)),
    initialValue: first ? _first : _last,
    isExpanded: true,
    decoration: InputDecoration(labelText: first ? '开始节次' : '结束节次'),
    items: [
      for (final i in _sections)
        DropdownMenuItem(value: i, child: Text('第 $i 节')),
    ],
    onChanged: (value) {
      if (value == null) return;
      setState(() {
        if (first) {
          _first = value;
          if (_last < _first) _last = _first;
        } else {
          _last = value;
          if (_first > _last) _first = _last;
        }
        _time.text = ScheduleSlot.rangeFor(_slots, _period);
      });
    },
  );

  String? _validateTime(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    final m = RegExp(
      r'^([01]?\d|2[0-3]):([0-5]\d)\s*-\s*([01]?\d|2[0-3]):([0-5]\d)$',
    ).firstMatch(value.trim());
    if (m == null) return '请按 08:00-09:40 格式填写';
    int minutes(int i) => int.parse(m[i]!) * 60 + int.parse(m[i + 1]!);
    return minutes(1) < minutes(3) ? null : '结束时间须晚于开始时间';
  }

  Future<void> _submit() async {
    if (_saving || !_form.currentState!.validate()) return;
    if (_weeks.isEmpty) {
      _message(context, '请至少选择一周');
      return;
    }
    if (_snapshot != _store.schedule || _account != _store.account) {
      _message(context, '课表已更新，请重新打开编辑页');
      return;
    }
    final old = widget.course;
    final unchanged =
        old != null && old.startSection == _first && old.endSection == _last;
    final weeks = _weekly ? <int>[] : (_weeks.toList()..sort());
    final sections = unchanged ? old.sections : _period;
    final entered = _time.text.replaceAll(RegExp(r'\s'), '');
    // Persist the school's time for an unmodified slot. Otherwise changing
    // a note under summer hours would pin that time in winter as well.
    final time = entered == ScheduleSlot.rangeFor(_slots, sections)
        ? ScheduleSlot.rangeFor(
            _store.originalSchedule?.slots ?? ScheduleSlot.fallback,
            sections,
          )
        : entered;
    final course = Course(
      editId: old?.editId ?? '',
      name: _name.text.trim(),
      teacher: _teacher.trim(),
      room: _room.trim(),
      note: _note.trim(),
      colorValue: _color,
      flag: old?.flag ?? '',
      day: _day,
      sections: sections,
      weeks: weeks,
      timeRange: time,
      timeLabel: unchanged
          ? old.timeLabel
          : _first == _last
          ? '第$_first节'
          : '第$_first-$_last节',
    );
    final edits = _store.edits;
    final adjusted =
        _weeks
            .where(
              (week) => edits.dayAdjusted(
                _store.editingSemesterStart,
                _store.maxWeek,
                week,
                _day,
              ),
            )
            .toList()
          ..sort();
    if (widget.once && adjusted.isNotEmpty) {
      _message(context, '目标日期已有调休安排，请先撤销调休或选择其他日期');
      return;
    }
    final next = old == null
        ? edits.add(course)
        : widget.once
        ? edits.move(widget.series!, old.movedFromWeek ?? widget.week, course)
        : edits.update(_store.originalSchedule, course);
    setState(() => _saving = true);
    final ok = await saveScheduleEdits(
      context,
      next,
      adjustmentWarning: adjusted.isEmpty
          ? null
          : '第 ${adjusted.join('、')} 周的${ScheduleData.weekdayNames[_day - 1]}已有调休。课程会保存到调休前的课表，这些日期仍按调休安排显示。',
    );
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final maxWeek = _snapshot?.maxWeek ?? 20;
    final title = widget.once
        ? '单次调课'
        : widget.course == null
        ? '添加课程或活动'
        : '编辑全部周次';
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          TextButton(
            onPressed: _saving ? null : _submit,
            child: const Text('保存'),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          child: Form(
            key: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _name,
                  decoration: const InputDecoration(labelText: '课程或活动名称'),
                  validator: (s) =>
                      s == null || s.trim().isEmpty ? '请填写名称' : null,
                ),
                if (widget.course == null)
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final text in ['自习', '社团活动'])
                        ActionChip(
                          label: Text(text),
                          onPressed: () => _name.text = text,
                        ),
                    ],
                  ),
                const SizedBox(height: 14),
                DropdownButtonFormField<int>(
                  initialValue: _day,
                  decoration: const InputDecoration(labelText: '星期'),
                  items: [
                    for (var i = 1; i <= 7; i++)
                      DropdownMenuItem(
                        value: i,
                        child: Text(ScheduleData.weekdayNames[i - 1]),
                      ),
                  ],
                  onChanged: (v) => _day = v ?? _day,
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(child: _sectionPicker(true)),
                    const SizedBox(width: 12),
                    Expanded(child: _sectionPicker(false)),
                  ],
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _time,
                  validator: _validateTime,
                  decoration: const InputDecoration(
                    labelText: '时间（选填）',
                    hintText: '08:00-09:40',
                    helperText: '可按实际时间修改。留空时日历将按全天事件导出。',
                    helperMaxLines: 3,
                  ),
                ),
                const SizedBox(height: 14),
                TextFormField(
                  initialValue: _room,
                  decoration: const InputDecoration(labelText: '地点'),
                  onChanged: (v) => _room = v,
                ),
                const SizedBox(height: 14),
                TextFormField(
                  initialValue: _teacher,
                  decoration: const InputDecoration(labelText: '教师或负责人'),
                  onChanged: (v) => _teacher = v,
                ),
                const SizedBox(height: 14),
                TextFormField(
                  initialValue: _note,
                  minLines: 1,
                  maxLines: 4,
                  decoration: const InputDecoration(labelText: '备注'),
                  onChanged: (v) => _note = v,
                ),
                const SizedBox(height: 20),
                Text('颜色', style: theme.textTheme.titleSmall),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ChoiceChip(
                      label: const Text('自动'),
                      selected: _color == null,
                      onSelected: (_) => setState(() => _color = null),
                    ),
                    for (final s in courseSwatches)
                      IconButton(
                        tooltip: s.$6,
                        isSelected: _color == s.$2,
                        onPressed: () => setState(() => _color = s.$2),
                        icon: CircleAvatar(
                          radius: 15,
                          backgroundColor: Color(
                            theme.brightness == Brightness.dark ? s.$3 : s.$1,
                          ),
                          child: _color == s.$2
                              ? Icon(
                                  Icons.check_rounded,
                                  size: 22,
                                  color: Color(
                                    theme.brightness == Brightness.dark
                                        ? s.$4
                                        : s.$2,
                                  ),
                                )
                              : Icon(
                                  Icons.circle,
                                  size: 12,
                                  color: Color(s.$5),
                                ),
                        ),
                      ),
                  ],
                ),
                if (_color case final int color)
                  Row(
                    children: [
                      CircleAvatar(radius: 12, backgroundColor: Color(color)),
                      Expanded(
                        child: Slider(
                          semanticFormatterCallback: (v) => '色相 ${v.round()} 度',
                          activeColor: Color(color),
                          value: HSVColor.fromColor(Color(color)).hue,
                          min: 0,
                          max: 360,
                          divisions: 120,
                          onChanged: (v) => setState(
                            () => _color = HSVColor.fromAHSV(
                              1,
                              v,
                              .75,
                              .62,
                            ).toColor().toARGB32(),
                          ),
                        ),
                      ),
                    ],
                  ),
                const SizedBox(height: 16),
                Text(
                  widget.once ? '调至第 ${_weeks.single} 周' : '周次',
                  style: theme.textTheme.titleSmall,
                ),
                if (!widget.once)
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final (label, predicate)
                          in <(String, bool Function(int))>[
                            ('每周', (_) => true),
                            ('单周', (i) => i.isOdd),
                            ('双周', (i) => i.isEven),
                            ('仅本周', (i) => i == widget.week),
                          ])
                        TextButton(
                          onPressed: () => setState(() {
                            _weekly = label == '每周';
                            _weeks
                              ..clear()
                              ..addAll([
                                for (var i = 1; i <= maxWeek; i++)
                                  if (predicate(i)) i,
                              ]);
                          }),
                          child: Text(label),
                        ),
                    ],
                  ),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (var i = 1; i <= maxWeek; i++)
                      FilterChip(
                        label: Text('$i'),
                        showCheckmark: false,
                        selected: _weeks.contains(i),
                        onSelected: (selected) => setState(() {
                          _weekly = false;
                          if (widget.once) _weeks.clear();
                          if (widget.once || selected) {
                            _weeks.add(i);
                          } else {
                            _weeks.remove(i);
                          }
                        }),
                      ),
                  ],
                ),
                const SizedBox(height: 18),
                Text('更改仅保存在本机，不会修改教务系统。', style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
