part of 'tasks.dart';

Future<void> _edit(
  BuildContext context,
  TaskStore store, {
  TaskItem? original,
  TaskCourse? course,
  DateTime? day,
  DateTime? suggestedDue,
  TaskShareData? share,
}) async {
  final owner = store.session;
  if (owner.key.isEmpty) {
    _message(context, '请先配置教务账号');
    return;
  }
  await store.ensureLoaded();
  if (!context.mounted || owner != store.session) return;
  if (store.failed) {
    _message(context, '读取待办失败，请稍后重试');
    return;
  }
  await Navigator.push(
    context,
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => _TaskEditor(
        store: store,
        owner: owner,
        original: original,
        course: course,
        day: day,
        suggestedDue: suggestedDue,
        share: share,
      ),
    ),
  );
}

class _TaskEditor extends StatefulWidget {
  const _TaskEditor({
    required this.store,
    required this.owner,
    this.original,
    this.course,
    this.day,
    this.suggestedDue,
    this.share,
  });
  final DateTime? day;
  final DateTime? suggestedDue;
  final TaskShareData? share;
  final TaskStore store;
  final TaskSession owner;
  final TaskItem? original;
  final TaskCourse? course;

  @override
  State<_TaskEditor> createState() => _TaskEditorState();
}

class _TaskEditorState extends State<_TaskEditor> {
  late final _title = TextEditingController(
    text: widget.original?.title ?? _shareTitle(widget.share),
  );
  late final _note = TextEditingController(
    text:
        widget.original?.note ??
        widget.share?.text.characters.take(2000).toString(),
  );
  late final _images = [
    ...?widget.original?.images,
    ...?widget.share?.files.where(TaskImages.valid),
  ];
  late final _documents = [
    ...?widget.original?.documents,
    ...?widget.share?.files.where(TaskImages.validDocument),
  ];
  late final _steps = [...?widget.original?.subtasks];
  late TaskPriority _priority =
      widget.original?.priority ?? TaskPriority.normal;
  final _copies = <String>{};
  late TaskCourse? _course = widget.original?.course ?? widget.course;
  late DateTime _due;
  late bool _weekly = widget.original?.weekly ?? false;
  bool _busy = false;
  bool _required = false;
  bool get _current => mounted && widget.owner == widget.store.session;
  bool get _archived => widget.original?.done == true;

  @override
  void initState() {
    super.initState();
    final now = widget.day ?? widget.store.clock();
    _due =
        widget.original?.due ??
        widget.suggestedDue ??
        DateTime(now.year, now.month, now.day, 23, 59);
  }

  @override
  void dispose() {
    _title.dispose();
    _note.dispose();
    unawaited(widget.store.discardDraft(_copies));
    super.dispose();
  }

  Future<void> _save() async {
    if (_title.text.trim().isEmpty) {
      setState(() => _required = true);
      return;
    }
    setState(() => _busy = true);
    try {
      final original = widget.original;
      final task = TaskItem(
        id: original?.id,
        title: _title.text,
        note: _note.text.trim(),
        due: _due,
        course: _course,
        weekly: _weekly,
        completedAt: original?.completedAt,
        images: _images,
        documents: _documents,
        priority: _priority,
        subtasks: _steps,
      );
      await widget.store.save(widget.owner, task, original: original);
      if (mounted && _current) Navigator.pop(context);
    } catch (_) {
      if (mounted && _current) _message(context, '保存失败，请重新打开待办后重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editStep([int? index]) async {
    final step = index == null ? null : _steps[index];
    var text = step?.title ?? '';
    final value = await showDialog<String>(
      animationStyle: AnimationStyle.noAnimation,
      context: context,
      builder: (context) {
        context.watch<SettingsStore>();
        if (!_current) return const AlertDialog(content: Text('账号已变化'));
        void submit() {
          if (text.trim().isNotEmpty) Navigator.pop(context, text.trim());
        }

        return AlertDialog(
          title: Text(step == null ? '添加子任务' : '编辑子任务'),
          content: TextFormField(
            initialValue: text,
            autofocus: true,
            maxLength: 100,
            decoration: const InputDecoration(labelText: '子任务标题'),
            onChanged: (value) => text = value,
            onFieldSubmitted: (_) => submit(),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(onPressed: submit, child: const Text('确定')),
          ],
        );
      },
    );
    if (!_current || value == null) return;
    setState(() {
      if (index == null) {
        _steps.add(TaskSubtask(value));
      } else {
        _steps[index] = TaskSubtask(value, done: step!.done);
      }
    });
  }

  Future<void> _pickAttachment({bool document = false}) async {
    final store = widget.store;
    setState(() => _busy = true);
    try {
      final name = await store.images.pick(document: document);
      if (name == null) return;
      if (!_current) {
        await store.discardDraft([name]);
        return;
      }
      _copies.add(name);
      (document ? _documents : _images).add(name);
    } catch (_) {
      if (mounted && _current) {
        _message(
          context,
          document ? '请使用 20 MB 以内的 PDF 或 Word 文档' : '请使用 20 MB 以内的常用图片',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _chooseCourse(ScheduleData schedule) async {
    final choices = <String, Course>{};
    for (final c in schedule.courses) {
      choices.putIfAbsent(TaskCourse.link(schedule, c).series, () => c);
    }
    final courses = choices.values.toList();
    final result = await showModalBottomSheet<Course>(
      sheetAnimationStyle: AnimationStyle.noAnimation,
      context: context,
      builder: (context) {
        final settings = context.watch<SettingsStore>();
        if (!_current || settings.schedule != schedule) {
          return const Center(child: Text('课表已更新，请重新打开'));
        }
        return SafeArea(
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: courses.length,
            itemBuilder: (context, index) {
              final course = courses[index];
              final details = [
                course.teacher,
                if (course.day >= 1 && course.day <= 7)
                  '周${'一二三四五六日'[course.day - 1]}',
                course.periodLabel,
                course.room,
                if (course.weeks.isNotEmpty) '第 ${course.weeks.join('、')} 周',
              ].where((value) => value.isNotEmpty);
              return ListTile(
                title: Text(course.name),
                subtitle: Text(details.join(' · ')),
                onTap: () => Navigator.pop(context, course),
              );
            },
          ),
        );
      },
    );
    if (_current && result != null) {
      setState(() => _course = TaskCourse.link(schedule, result));
    }
  }

  Future<void> _chooseDate() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _due,
      firstDate: DateTime(1900),
      lastDate: DateTime(9999, 12, 31),
    );
    if (_current && date != null) {
      setState(
        () => _due = DateTime(
          date.year,
          date.month,
          date.day,
          _due.hour,
          _due.minute,
        ),
      );
    }
  }

  Future<void> _chooseTime() async {
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_due),
    );
    if (_current && time != null) {
      setState(
        () => _due = DateTime(
          _due.year,
          _due.month,
          _due.day,
          time.hour,
          time.minute,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsStore>();
    if (!_current || widget.store.settings != settings) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('账号已变化，请重新打开待办')),
      );
    }
    final schedule = settings.schedule;
    final course = _course;
    final linked = course?.resolve(schedule);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.original != null
              ? '编辑待办'
              : widget.share != null
              ? '分享草稿'
              : widget.course != null
              ? '添加作业'
              : '新建待办',
        ),
        actions: [
          TextButton(onPressed: _busy ? null : _save, child: const Text('保存')),
        ],
      ),
      body: SafeArea(
        child: AbsorbPointer(
          absorbing: _busy,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
            children: [
              if (widget.share case final share?) ...[
                const Text('确认标题和截止时间后保存，返回将丢弃草稿。'),
                if (share.skipped)
                  Text(
                    '部分附件无法读取、格式不支持或超过限制。',
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                if (share.text.characters.length > 2000)
                  const Text('备注已截取前 2000 字。'),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: _title,
                maxLength: 100,
                decoration: InputDecoration(
                  labelText: '标题',
                  errorText: _required ? '请填写标题' : null,
                ),
                onChanged: (_) {
                  if (_required) setState(() => _required = false);
                },
              ),
              TextField(
                controller: _note,
                minLines: 2,
                maxLines: 6,
                maxLength: 2000,
                decoration: const InputDecoration(labelText: '备注（选填）'),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  course == null ? '关联课程' : _courseLabel(course, schedule),
                ),
                subtitle: Text(
                  course != null && linked == null
                      ? '原作业已保留，可重新关联'
                      : schedule == null || schedule.courses.isEmpty
                      ? '暂无课程，可稍后关联'
                      : linked == null
                      ? '选填'
                      : '${course!.semester} · ${linked.periodLabel}',
                ),
                onTap: schedule == null || schedule.courses.isEmpty
                    ? null
                    : () => _chooseCourse(schedule),
                trailing: course == null
                    ? const Icon(Icons.chevron_right_rounded)
                    : IconButton(
                        tooltip: '解除关联',
                        icon: const Icon(Icons.link_off_rounded),
                        onPressed: () => setState(() => _course = null),
                      ),
              ),
              const Divider(),
              const SectionLabel(text: '截止时间'),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  OutlinedButton.icon(
                    onPressed: _chooseDate,
                    icon: const Icon(Icons.event_outlined),
                    label: Text(_date(_due)),
                  ),
                  OutlinedButton.icon(
                    onPressed: _chooseTime,
                    icon: const Icon(Icons.schedule_rounded),
                    label: Text(_time(_due)),
                  ),
                ],
              ),
              if (!_archived)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('每周重复'),
                  subtitle: _weekly ? const Text('完成本次后保留下一周，重开仅恢复当次') : null,
                  value: _weekly,
                  onChanged: (value) => setState(() => _weekly = value),
                )
              else
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('已归档，重新打开后可调整重复设置。'),
                ),
              const Divider(),
              const SectionLabel(text: '优先级'),
              Wrap(
                spacing: 8,
                children: [
                  for (final value in TaskPriority.values)
                    ChoiceChip(
                      label: Text(value.label),
                      selected: _priority == value,
                      onSelected: (_) => setState(() => _priority = value),
                    ),
                ],
              ),
              SectionLabel(
                text:
                    '子任务 ${_steps.where((step) => step.done).length}/${_steps.length}',
                trailing: IconButton(
                  tooltip: '添加子任务',
                  onPressed: _editStep,
                  icon: const Icon(Icons.add_rounded),
                ),
              ),
              for (final (i, step) in _steps.indexed)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Checkbox(
                    value: step.done,
                    onChanged: (done) => setState(
                      () => _steps[i] = TaskSubtask(step.title, done: done!),
                    ),
                  ),
                  title: Text(
                    step.title,
                    style: TextStyle(
                      decoration: step.done ? TextDecoration.lineThrough : null,
                    ),
                  ),
                  onTap: () => _editStep(i),
                  trailing: IconButton(
                    tooltip: '删除子任务',
                    onPressed: () => setState(() => _steps.removeAt(i)),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ),
              const Divider(),
              SectionLabel(
                text: '图片附件',
                trailing: widget.store.images.supported
                    ? IconButton(
                        tooltip: '添加图片',
                        onPressed: _pickAttachment,
                        icon: const Icon(Icons.add_photo_alternate_outlined),
                      )
                    : null,
              ),
              if (_images.isNotEmpty)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final name in _images)
                      _Attachment(
                        key: ValueKey(name),
                        editor: widget,
                        name: name,
                        remove: () => setState(() => _images.remove(name)),
                      ),
                  ],
                ),
              SectionLabel(
                text: 'PDF / Word 文档',
                trailing: widget.store.images.supported
                    ? IconButton(
                        tooltip: '添加文档',
                        onPressed: () => _pickAttachment(document: true),
                        icon: const Icon(Icons.attach_file_rounded),
                      )
                    : null,
              ),
              for (final (i, name) in _documents.indexed)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.description_outlined),
                  title: Text(
                    '文档 ${i + 1} · ${name.split('.').last.toUpperCase()}',
                  ),
                  subtitle: const Text('只读预览文档'),
                  onTap: () async {
                    final opened = await widget.store.images.openDocument(name);
                    if (!opened && context.mounted && _current) {
                      _message(context, '文档已失效或当前设备无法预览');
                    }
                  },
                  trailing: IconButton(
                    tooltip: '移除文档',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => setState(() => _documents.removeAt(i)),
                  ),
                ),
              Text(
                widget.store.images.supported
                    ? '附件每份限 20 MB，副本保存在本机私有目录。删除最后一条引用后，副本会自动清理。'
                    : '请在 Android 或 iOS 端添加图片和文档。',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              Text(
                '桌面组件可能显示待办标题，不会显示备注、课程、子任务和附件。',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Attachment extends StatefulWidget {
  const _Attachment({
    super.key,
    required this.editor,
    required this.name,
    required this.remove,
  });
  final _TaskEditor editor;
  final String name;
  final VoidCallback remove;

  @override
  State<_Attachment> createState() => _AttachmentState();
}

class _AttachmentState extends State<_Attachment> {
  late final _bytes = widget.editor.store.images.read(widget.name);

  Widget _image(Uint8List data, {bool preview = false}) => Image.memory(
    data,
    cacheWidth: preview ? null : 240,
    fit: preview ? BoxFit.contain : BoxFit.cover,
    errorBuilder: (_, _, _) => const Center(child: Text('图片无法显示')),
  );

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 112,
    child: Stack(
      fit: StackFit.expand,
      children: [
        FutureBuilder<Uint8List?>(
          future: _bytes,
          builder: (context, snapshot) {
            final bytes = snapshot.data;
            if (bytes == null) {
              return Center(
                child: Text(
                  snapshot.connectionState == ConnectionState.done
                      ? '图片已失效'
                      : '加载中',
                ),
              );
            }
            final editor = widget.editor;
            return InkWell(
              onTap: () => showDialog<void>(
                animationStyle: AnimationStyle.noAnimation,
                context: context,
                builder: (context) {
                  final settings = context.watch<SettingsStore>();
                  if (settings != editor.store.settings ||
                      editor.store.session != editor.owner) {
                    return const SizedBox.shrink();
                  }
                  return Dialog.fullscreen(
                    child: SafeArea(
                      child: Column(
                        children: [
                          const Align(
                            alignment: Alignment.topRight,
                            child: CloseButton(),
                          ),
                          Expanded(
                            child: InteractiveViewer(
                              child: _image(bytes, preview: true),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              child: _image(bytes),
            );
          },
        ),
        Positioned(
          right: 0,
          top: 0,
          child: IconButton.filledTonal(
            tooltip: '移除图片',
            onPressed: widget.remove,
            icon: const Icon(Icons.close_rounded),
          ),
        ),
      ],
    ),
  );
}
