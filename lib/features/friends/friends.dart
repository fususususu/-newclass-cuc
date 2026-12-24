import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/schedule_data.dart';
import '../../core/storage/settings_store.dart';
import '../calendar/campus_calendar.dart' show schoolTerm;
import 'friend_plan.dart';
import 'friend_share.dart';
import 'friend_store.dart';
import 'friend_week.dart';

class FriendsPage extends StatelessWidget {
  const FriendsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsStore>();
    return Scaffold(
      appBar: AppBar(title: const Text('好友课表')),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: settings.isConfigured
                ? _Friends(
                    settings,
                    key: ValueKey((settings.account, settings.revision)),
                  )
                : const Center(child: Text('请先完成账号设置')),
          ),
        ),
      ),
    );
  }
}

class _Friends extends StatefulWidget {
  const _Friends(this.settings, {super.key});
  final SettingsStore settings;
  @override
  State<_Friends> createState() => _FriendsState();
}

class _FriendsState extends State<_Friends> {
  late final _store = FriendStore(widget.settings);
  List<FriendCopy>? _items;
  final _excluded = <String>{};
  bool _failed = false, _working = false;
  ScheduleData? _last;
  DateTime? _lastStart;
  FriendPlan? _mine;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final items = await _store.load();
      if (!mounted) return;
      // 账号/revision 已变化时此前直接跳过 setState，页面
      // 永久停在转圈；改为明确失败态可点重试。
      if (!_store.current) {
        setState(() => _failed = true);
        return;
      }
      setState(() {
        _items = items;
        _failed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _manage({
    FriendCopy? original,
    bool importing = false,
    bool delete = false,
  }) async {
    if (_working || !_store.current) return;
    setState(() => _working = true);
    try {
      final next = [..._items!];
      FriendCopy? updated;
      if (delete) {
        final confirmed = await showDialog<bool>(
          animationStyle: AnimationStyle.noAnimation,
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('删除好友课表？'),
            content: Text('将从本机删除「${original!.name}」的课表副本和备注。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('删除'),
              ),
            ],
          ),
        );
        if (confirmed != true || !mounted) return;
        next.remove(original);
      } else {
        final document = importing
            ? await pickFriend(context)
            : original!.document;
        if (document == null || !mounted || !_store.current) return;
        final plan = FriendPlan.decode(document);
        final same = next
            .where((e) => e.document == document && e != original)
            .firstOrNull;
        updated = await showDialog<FriendCopy>(
          animationStyle: AnimationStyle.noAnimation,
          context: context,
          builder: (context) => _Editor(
            owner: _store,
            original: original,
            importing: importing,
            document: document,
            plan: plan,
            taken: {
              for (final e in next)
                if (e != original) e.name,
            },
            duplicate: same?.name,
          ),
        );
        if (updated == null || !mounted) return;
        if (original == null) {
          next.add(updated);
        } else {
          next[next.indexOf(original)] = updated;
        }
      }
      await _store.save(next);
      if (!mounted || !_store.current) return;
      setState(() {
        if (original != null &&
            _excluded.remove(original.name) &&
            updated != null) {
          _excluded.add(updated.name);
        }
        _items = next;
      });
      if (importing) _message('已保存${updated!.name}的只读课表');
    } catch (e) {
      if (!mounted) return;
      _message(friendError(e));
      if (e is StateError) await _load();
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  void _toggle(String name) => setState(() {
    if (!_excluded.remove(name)) _excluded.add(name);
  });

  Widget _person(Participant person, [FriendCopy? copy]) {
    final selected = !_excluded.contains(person.name);
    return Row(
      children: [
        Expanded(
          child: CheckboxListTile(
            value: selected,
            onChanged: (_) => _toggle(person.name),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            activeColor: person.color,
            title: Row(
              children: [
                Icon(Icons.circle, color: person.color, size: 11),
                const SizedBox(width: 7),
                Expanded(child: Text(person.name)),
              ],
            ),
            subtitle: Text(friendRange(person.plan)),
          ),
        ),
        if (copy != null)
          PopupMenuButton<String>(
            tooltip: '管理${copy.name}',
            enabled: !_working,
            onSelected: (v) => _manage(
              original: copy,
              importing: v == 'update',
              delete: v == 'delete',
            ),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'edit', child: Text('修改备注与颜色')),
              PopupMenuItem(value: 'update', child: Text('更新课表副本')),
              PopupMenuItem(value: 'delete', child: Text('删除好友课表')),
            ],
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return Center(
        child: TextButton(onPressed: _load, child: const Text('好友记录读取失败，点此重试')),
      );
    }
    final items = _items;
    if (items == null) return const Center(child: CircularProgressIndicator());
    final settings = widget.settings;
    final data = settings.schedule, start = settings.semesterStart;
    if (_last != data || _lastStart != start) {
      _last = data;
      _lastStart = start;
      _mine = null;
      if (data != null && start != null) {
        try {
          _mine = FriendPlan.fromSchedule(
            data,
            start,
            official: schoolTerm(data.semester),
            privacy: const FriendPrivacy(room: true, teacher: true),
          );
        } on FormatException {
          _mine = null;
        }
      }
    }
    final theme = Theme.of(context);
    final people = <Participant>[
      if (_mine != null)
        (name: '我', color: theme.colorScheme.primary, plan: _mine!),
      for (final e in items)
        (name: e.name, color: Color(e.color), plan: e.plan),
    ];
    final selected = people.where((p) => !_excluded.contains(p.name)).toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
      children: [
        Card(
          margin: EdgeInsets.zero,
          color: theme.colorScheme.surfaceContainerLowest,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    FilledButton.icon(
                      onPressed: _working
                          ? null
                          : () => _manage(importing: true),
                      icon: const Icon(Icons.person_add_alt_1_outlined),
                      label: const Text('添加好友'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _working || _mine == null
                          ? null
                          : () => Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                builder: (_) =>
                                    FriendSharePage(_store, data!, start!),
                              ),
                            ),
                      icon: const Icon(Icons.qr_code_rounded),
                      label: const Text('分享我的课表'),
                    ),
                  ],
                ),
                if (_mine == null) const Text('暂无可用的个人课表，仍可导入并查看好友课表。'),
                if (items.isEmpty)
                  const Text('请好友分享二维码或课表文件。导入的只读副本独立保存在本机，不会改动你的课表。')
                else
                  Text(
                    '勾选参与人 · 已选 ${selected.length} 人',
                    style: theme.textTheme.titleSmall,
                  ),
                if (_mine != null) _person(people.first),
                for (final (i, e) in items.indexed)
                  _person(people[i + (_mine == null ? 0 : 1)], e),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        if (items.isNotEmpty && selected.isEmpty)
          const Center(child: Text('请至少选择一张课表')),
        if (items.isNotEmpty && selected.isNotEmpty) FriendWeek(selected),
      ],
    );
  }
}

class _Editor extends StatefulWidget {
  const _Editor({
    required this.owner,
    required this.original,
    required this.importing,
    required this.document,
    required this.plan,
    required this.taken,
    this.duplicate,
  });
  final FriendStore owner;
  final FriendCopy? original;
  final bool importing;
  final String document;
  final FriendPlan plan;
  final Set<String> taken;
  final String? duplicate;
  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  late String _name = widget.original?.name ?? '';
  late int _color =
      widget.original?.color ??
      friendColors[widget.taken.length % friendColors.length];
  String? _error;

  void _save() {
    final name = _name.trim();
    if (!FriendCopy.validName(name) || widget.taken.contains(name)) {
      setState(
        () =>
            _error = widget.taken.contains(name) ? '该备注已使用' : '请填写有效备注，不能使用“我”',
      );
      return;
    }
    Navigator.pop(context, FriendCopy(name, _color, widget.document));
  }

  @override
  Widget build(BuildContext context) {
    context.watch<SettingsStore>();
    if (!widget.owner.current) {
      return const AlertDialog(title: Text('账号已切换，请返回'));
    }
    final plan = widget.plan;
    final visible = [
      if (plan.meetings.any((e) => e.title.isNotEmpty)) '课程名称',
      if (plan.meetings.any((e) => e.room.isNotEmpty)) '教室',
      if (plan.meetings.any((e) => e.teacher.isNotEmpty)) '教师',
    ];
    return AlertDialog(
      scrollable: true,
      title: Text(
        !widget.importing
            ? '修改备注与颜色'
            : widget.original == null
            ? '导入好友课表'
            : '更新课表副本',
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          if (widget.importing) ...[
            Text(
              '${friendRange(plan)}\n共 ${plan.meetings.length} 次课 · ${visible.isEmpty ? '仅忙碌时段' : visible.join('、')}',
            ),
            if (widget.original != null)
              Text('确认后将替换「${widget.original!.name}」的旧课表。'),
            if (widget.duplicate != null)
              Text('与「${widget.duplicate}」的课表相同，请确认是否另存。'),
          ],
          TextFormField(
            initialValue: _name,
            onChanged: (v) => _name = v,
            maxLength: 40,
            decoration: InputDecoration(labelText: '好友备注', errorText: _error),
          ),
          const Text('标记颜色'),
          Wrap(
            children: [
              for (final (i, color) in friendColors.indexed)
                IconButton(
                  tooltip: '颜色 ${i + 1}',
                  onPressed: () => setState(() => _color = color),
                  color: Color(color),
                  icon: Icon(
                    color == _color
                        ? Icons.check_circle
                        : Icons.circle_outlined,
                  ),
                ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _save,
          child: Text(widget.importing ? '确认导入' : '保存'),
        ),
      ],
    );
  }
}
