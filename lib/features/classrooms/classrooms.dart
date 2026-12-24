import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/schedule/sync_window.dart';
import '../../core/storage/settings_store.dart';
import '../../core/ui/app_ui.dart';
import '../../data/idle_classroom.dart';
import '../../data/idle_classroom_api.dart';
import '../../data/schedule_api.dart';
import '../schedule/captcha_sheet.dart';

part 'results.dart';

class ClassroomsPage extends StatelessWidget {
  const ClassroomsPage({super.key, this.clock = DateTime.now, this.apiFactory});

  final DateTime Function() clock;
  final IdleClassroomApi Function(SettingsStore, ClassroomCaptcha)? apiFactory;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<SettingsStore>();
    final owner = sha256.convert(utf8.encode(store.account)).toString();
    return Scaffold(
      appBar: AppBar(title: const Text('空教室')),
      body: SafeArea(
        child: _Classrooms(
          key: ValueKey((store, owner, store.revision)),
          page: this,
          store: store,
          favoritesKey: 'classrooms.favorites.$owner',
        ),
      ),
    );
  }
}

class _Classrooms extends StatefulWidget {
  const _Classrooms({
    super.key,
    required this.page,
    required this.store,
    required this.favoritesKey,
  });
  final ClassroomsPage page;
  final SettingsStore store;
  final String favoritesKey;

  @override
  State<_Classrooms> createState() => _ClassroomsState();
}

class _ClassroomsState extends State<_Classrooms> {
  late final IdleClassroomApi _api;
  late final Timer _timer;
  late DateTime _today, _date;
  late bool _paused;
  ClassroomOptions? _options;
  late String _node;
  bool _dateConfirmed = false;
  List<IdleClassroom>? _rooms;
  String? _error, _updated;
  bool _busy = false;
  SharedPreferences? _prefs;
  Set<String> _favorites = {};
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final now = widget.page.clock();
    _date = _today = classroomToday(now);
    _node = currentClassroomPeriod(
      now,
      widget.store.schedule?.slots ?? const [],
    );
    _paused = ScheduleWindow.paused(now);
    _api =
        widget.page.apiFactory?.call(widget.store, _ask) ??
        IdleClassroomApi(widget.store, _ask, clock: widget.page.clock);
    _timer = Timer.periodic(const Duration(minutes: 1), (_) {
      final instant = widget.page.clock();
      final today = classroomToday(instant);
      final paused = ScheduleWindow.paused(instant);
      if (_today == today && _paused == paused) return;
      setState(() {
        _paused = paused;
        _today = today;
        if (_date.isBefore(today)) {
          _date = today;
          _node = currentClassroomPeriod(
            instant,
            widget.store.schedule?.slots ?? const [],
          );
          _rooms = null;
        }
        _error = null;
      });
    });
    _readFavorites();
  }

  @override
  void dispose() {
    _timer.cancel();
    _api.close();
    super.dispose();
  }

  Future<String?> _ask(CaptchaChallenge challenge, String? notice) async {
    if (!mounted) return null;
    return showCaptchaSheet(context, challenge, notice: notice);
  }

  Future<void> _readFavorites() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      final saved = prefs.get(widget.favoritesKey);
      setState(() {
        _prefs = prefs;
        if (saved is List) _favorites = saved.whereType<String>().toSet();
      });
    } catch (_) {
      if (mounted) setState(() => _error = '本地收藏暂不可用');
    }
  }

  Future<void> _favorite(String id) async {
    if (_saving || _prefs == null) return;
    final updated = {..._favorites};
    if (!updated.remove(id)) updated.add(id);
    setState(() => _saving = true);
    try {
      final saved = await _prefs!.setStringList(
        widget.favoritesKey,
        updated.toList(),
      );
      if (!saved) throw StateError('保存失败');
      if (mounted) setState(() => _favorites = updated);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('收藏保存失败')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _select(DateTime date, String node) {
    if (date == _date && node == _node) return;
    setState(() {
      _date = date;
      _node = node;
      _rooms = null;
      _error = null;
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on ScheduleException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '查询失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _query() => _run(() async {
    _rooms = null;
    if (!classroomPeriods.containsKey(_node) &&
        _node != '0102' &&
        (_options?.nodes.isEmpty ?? true)) {
      _options = await _api.loadOptions(date: false);
      if (!mounted) return;
    }
    final result = await _api.query(_date, _node);
    if (!mounted) return;
    final local = widget.page.clock().toUtc().add(const Duration(hours: 8));
    setState(() {
      _rooms = result.rooms;
      _dateConfirmed = result.dateConfirmed;
      _updated = '${local.hour}:${local.minute.toString().padLeft(2, '0')}';
    });
  });

  Future<void> _choose(bool date) => _run(() async {
    final cached = _options;
    final options =
        cached != null &&
            (date ? cached.lastDate != null : cached.nodes.isNotEmpty)
        ? cached
        : _options = await _api.loadOptions(date: date);
    if (!mounted) return;
    setState(() => _busy = false);
    if (date) {
      final last = options.lastDate;
      if (last == null || last.isBefore(_today)) {
        _options = null;
        throw const ScheduleException('教务未提供有效日期范围，暂不能选择其他日期');
      }
      final picked = await showDatePicker(
        context: context,
        initialDate: _date,
        currentDate: _today,
        firstDate: _today,
        lastDate: last,
      );
      if (mounted && picked != null) _select(picked, _node);
    } else {
      final nodes = options.nodes;
      if (nodes.isEmpty) {
        _options = null;
        throw const ScheduleException('教务未提供可选节次，请使用快捷时段');
      }
      final picked = await _rangeDialog(context, nodes, _node);
      if (mounted && picked != null) _select(_date, picked);
    }
  });

  @override
  Widget build(BuildContext context) {
    final disabled =
        _busy ||
        _paused ||
        widget.store.account.isEmpty ||
        widget.store.password.isEmpty;
    final scheme = Theme.of(context).colorScheme;
    final periods = {
      if (_options == null ||
          _options!.nodes.isEmpty ||
          _options!.nodes.contains(1) && _options!.nodes.contains(2))
        '0102',
      if (!classroomPeriods.containsKey(_node)) _node,
      ...classroomPeriods.keys,
    };
    final notice = _paused
        ? ScheduleWindow.message
        : widget.store.account.isEmpty || widget.store.password.isEmpty
        ? '请先在设置中填写教务账号和密码'
        : _error;
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          sliver: SliverToBoxAdapter(
            child: Card(
              margin: EdgeInsets.zero,
              color: scheme.surfaceContainerLow,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SectionLabel(text: '使用日期与时段 · 北京时间'),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        OutlinedButton.icon(
                          onPressed: disabled ? null : () => _choose(true),
                          icon: const Icon(
                            Icons.calendar_today_outlined,
                            size: 18,
                          ),
                          label: Text(
                            '${_date == _today ? '今天 ' : ''}${_date.month}月${_date.day}日',
                          ),
                        ),
                        TextButton.icon(
                          onPressed: disabled ? null : () => _choose(false),
                          icon: const Icon(Icons.tune, size: 18),
                          label: const Text('自选节次'),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final period in periods)
                          ChoiceChip(
                            selected: period == _node,
                            label: Text(classroomPeriodLabel(period)),
                            onSelected: disabled
                                ? null
                                : (_) => _select(_date, period),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    PrimaryButton(
                      label: _busy ? '正在加载' : '查询空教室',
                      icon: Icons.search,
                      loading: _busy,
                      onPressed: disabled ? null : _query,
                    ),
                    if (_rooms != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        _dateConfirmed
                            ? '教务返回日期为 ${classroomDate(_date)}。'
                            : '已请求 ${classroomDate(_date)}，教务未返回日期，无法核实结果所属日期。',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                    if (notice != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        notice,
                        style: TextStyle(
                          color: _paused
                              ? scheme.onSurfaceVariant
                              : scheme.error,
                        ),
                      ),
                    ] else if (_rooms == null && !_busy) ...[
                      const SizedBox(height: 8),
                      Text(
                        '查询或选择日期、节次时将连接移动教务。',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        if (_rooms case final rooms?)
          _Results(
            key: ObjectKey(rooms),
            rooms: rooms,
            updated: _updated!,
            favorites: _favorites,
            toggle: _saving || _prefs == null ? null : _favorite,
          ),
      ],
    );
  }
}

Future<String?> _rangeDialog(
  BuildContext context,
  List<int> nodes,
  String node,
) {
  final start = node.length == 4 ? int.tryParse(node.substring(0, 2)) : null;
  final end = node.length == 4 ? int.tryParse(node.substring(2)) : null;
  var a = nodes.contains(start) ? start! : nodes.first;
  var b = nodes.contains(end)
      ? end!
      : start == null && nodes.length > 1
      ? nodes[1]
      : a;
  return showDialog<String>(
    animationStyle: AnimationStyle.noAnimation,
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        title: const Text('自选节次'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final first in [true, false])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: DropdownButtonFormField<int>(
                  key: ValueKey((first, a, b)),
                  initialValue: first ? a : b,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: first ? '开始节次' : '结束节次',
                  ),
                  items: [
                    for (final n in nodes)
                      DropdownMenuItem(value: n, child: Text('第 $n 节')),
                  ],
                  onChanged: (v) {
                    if (v == null) return;
                    update(() {
                      if (first) {
                        a = v;
                        if (b < a) b = a;
                      } else {
                        b = v;
                        if (a > b) a = b;
                      }
                    });
                  },
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, classroomRange(a, b)),
            child: const Text('确定'),
          ),
        ],
      ),
    ),
  );
}
