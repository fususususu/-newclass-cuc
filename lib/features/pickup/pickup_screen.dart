import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/ui/app_ui.dart';
import '../../data/pickup_api.dart';
import '../../data/pickup_history.dart';
import '../../data/pickup_orders.dart';

part 'pickup_cards.dart';

class PickupScreen extends StatefulWidget {
  const PickupScreen({super.key, this.embedded = false, this.onHistoryChanged});

  final bool embedded;
  final VoidCallback? onHistoryChanged;

  @override
  State<PickupScreen> createState() => _PickupScreenState();
}

class _PickupScreenState extends State<PickupScreen> {
  final _controller = TextEditingController();
  final _api = PickupApi();
  final _historyStore = PickupHistoryStore();
  final _results = <String, ({PickupResult? result, String? error})>{};
  PickupOwner? _owner;
  List<PickupHistoryEntry> _history = const [];
  late final AppLifecycleListener _lifecycle;
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _restoreLocalState);
    _restoreLocalState(initial: true);
  }

  Future<void> _restoreLocalState({bool initial = false}) async {
    try {
      final local = await withPickupStore(
        (store) async => (
          owner: store.owner,
          history: _historyStore.readLocked(store),
          last: _historyStore.lastLocked(store),
        ),
      );
      if (!mounted) return;
      final history = local?.history ?? const <PickupHistoryEntry>[];
      setState(() {
        _history = history;
        if (!initial && _owner != local?.owner) {
          _results.clear();
          _error = null;
          _controller.text = local?.last ?? '';
        } else if (initial && _controller.text.isEmpty) {
          _controller.text = local?.last ?? '';
        }
        _owner = local?.owner;
      });
    } catch (_) {
      _message('无法读取本地记录');
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _controller.dispose();
    _api.close();
    super.dispose();
  }

  void _message(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _paste() async {
    ClipboardData? data;
    try {
      data = await Clipboard.getData(Clipboard.kTextPlain);
    } catch (_) {
      _message('无法读取剪贴板，请手动粘贴');
      return;
    }
    if (mounted) await _submit(data?.text ?? '', paste: true);
  }

  Future<void> _submit(String text, {bool paste = false}) async {
    if (_loading) return;
    FocusScope.of(context).unfocus();
    if (!paste && PickupOrders.isCandidate(text.trim())) {
      await _query([text.trim()]);
      return;
    }
    final parsed = PickupOrders.parse(text);
    if (parsed.orders.isEmpty) {
      setState(
        () => _error = text.trim().isEmpty && !paste
            ? '请输入订单号'
            : '未识别到订单号，请检查是否粘贴了手机号或取件码',
      );
      return;
    }
    final orders = parsed.orders;
    final selected = orders.toSet();
    final confirmed = await showDialog<bool>(
      animationStyle: AnimationStyle.noAnimation,
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('确认订单号'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                parsed.truncated
                    ? '已去重，仅列出前 ${PickupOrders.limit} 单。确认后仅发送所选订单号给 AIKS。'
                    : '确认后仅发送所选订单号给 AIKS。',
              ),
              for (final order in orders)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(order),
                  value: selected.contains(order),
                  onChanged: (value) => update(() {
                    if (value == true) {
                      selected.add(order);
                    } else {
                      selected.remove(order);
                    }
                  }),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: selected.isEmpty
                  ? null
                  : () => Navigator.pop(context, true),
              child: const Text('确认查询'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || confirmed != true) return;
    await _query(orders.where(selected.contains).toList());
  }

  Future<void> _query(List<String> orders, {bool retry = false}) async {
    final owner = _owner;
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
      if (!retry) {
        _results.clear();
        _controller.text = orders.join(' ');
      }
      for (final order in orders) {
        _results[order] = (result: null, error: null);
      }
    });
    // Query sequentially to avoid a burst against the cabinet API.
    for (final order in orders) {
      if (owner != await currentPickupOwner() || !mounted) break;
      try {
        final result = await _api.query(order);
        if (!mounted) return;
        try {
          // A manual lookup still works without Keychain access, in memory only.
          if (owner == null) {
            if (await currentPickupOwner() != null) break;
          } else {
            final saved = await _historyStore.add(result, expected: owner);
            if (saved.isEmpty) break;
          }
        } catch (_) {
          if (owner != await currentPickupOwner()) break;
          _message('无法保存本次查询');
        }
        if (!mounted || _owner != owner) break;
        setState(() => _results[order] = (result: result, error: null));
      } catch (error) {
        if (owner != await currentPickupOwner() || !mounted) break;
        setState(
          () => _results[order] = (
            result: null,
            error: error is PickupException ? error.message : '查询失败，请稍后重试',
          ),
        );
      }
    }
    if (!mounted) return;
    await _restoreLocalState();
    if (!mounted) return;
    setState(() => _loading = false);
    widget.onHistoryChanged?.call();
  }

  Future<void> _delete([String? order]) async {
    final owner = _owner;
    if (owner == null) return;
    final all = order == null;
    final confirmed = await showDialog<bool>(
      animationStyle: AnimationStyle.noAnimation,
      context: context,
      builder: (context) => AlertDialog(
        title: Text(all ? '清空历史订单？' : '删除尾号 ${pickupOrderTail(order)} 的订单？'),
        content: Text(all ? '将移除全部本地订单记录。' : '将移除该订单的本地记录。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    try {
      if (all) {
        await _historyStore.clear(expected: owner);
      } else {
        await _historyStore.remove(order, expected: owner);
      }
      if (!mounted) return;
      setState(() {
        if (all) {
          _results.clear();
          _controller.clear();
        } else {
          _results.remove(order);
          if (_controller.text.contains(order)) {
            _controller.text = _results.keys.join(' ');
          }
        }
      });
      await _restoreLocalState();
      if (mounted) widget.onHistoryChanged?.call();
    } catch (_) {
      _message('删除失败，请重试');
    }
  }

  Widget _card(String order) {
    final (:result, :error) = _results[order]!;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: GestureDetector(
        onLongPress: _loading ? null : () => _delete(order),
        child: result != null
            ? _PickupTicket(result: result)
            : Card(
                child: ListTile(
                  title: Text('订单尾号 ${pickupOrderTail(order)}'),
                  subtitle: Text(error ?? '查询中…'),
                  trailing: error == null
                      ? null
                      : TextButton(
                          onPressed: _loading
                              ? null
                              : () => _query([order], retry: true),
                          child: const Text('重试'),
                        ),
                ),
              ),
      ),
    );
  }

  void _resetResult() => setState(() {
    _error = null;
    _results.clear();
  });

  Widget _input(ColorScheme scheme) {
    final field = TextField(
      controller: _controller,
      readOnly: _loading,
      minLines: 1,
      maxLines: 3,
      keyboardType: TextInputType.multiline,
      textInputAction: TextInputAction.search,
      onSubmitted: _submit,
      onChanged: (_) => _resetResult(),
      decoration: InputDecoration(
        labelText: '订单号',
        filled: true,
        fillColor: scheme.surfaceContainerLow,
        enabledBorder: OutlineInputBorder(
          borderSide: BorderSide.none,
          borderRadius: BorderRadius.circular(16),
        ),
        suffixIcon: _controller.text.isEmpty
            ? null
            : IconButton(
                tooltip: '清空输入',
                onPressed: _loading
                    ? null
                    : () {
                        _controller.clear();
                        _resetResult();
                      },
                icon: const Icon(Icons.close_rounded, size: 18),
              ),
      ),
    );
    final search = FilledButton(
      onPressed: _loading ? null : () => _submit(_controller.text),
      style: FilledButton.styleFrom(
        minimumSize: const Size(76, 56),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      child: _loading
          ? const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Text('查询'),
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LayoutBuilder(
              builder: (context, bounds) {
                final stacked =
                    bounds.maxWidth <
                    150 + MediaQuery.textScalerOf(context).scale(16) * 6;
                return stacked
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 10,
                        children: [field, search],
                      )
                    : Row(
                        spacing: 10,
                        children: [
                          Expanded(child: field),
                          search,
                        ],
                      );
              },
            ),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 4,
              children: [
                TextButton.icon(
                  onPressed: _loading ? null : _paste,
                  icon: const Icon(Icons.content_paste_rounded, size: 18),
                  label: const Text('粘贴识别'),
                ),
                Text(
                  '自动去重 · 最多 ${PickupOrders.limit} 单',
                  textAlign: TextAlign.end,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(_error!, style: TextStyle(color: scheme.error)),
              ),
          ],
        ),
      ),
    );
  }

  Widget _historyCard(List<PickupHistoryEntry> entries) => Card(
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        for (final (i, entry) in entries.indexed) ...[
          if (i > 0) const Divider(height: 1, indent: 16, endIndent: 16),
          _HistoryTile(
            entry: entry,
            onTap: _loading ? null : () => _query([entry.orderSn]),
            onDelete: _loading ? null : () => _delete(entry.orderSn),
          ),
        ],
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final current = [
      for (final group in PickupGroup.values)
        if (group != PickupGroup.collected)
          ..._history.where((e) => e.group == group),
    ];
    final collected = _history
        .where((e) => e.group == PickupGroup.collected)
        .toList();
    return Material(
      type: widget.embedded ? MaterialType.transparency : MaterialType.canvas,
      color: widget.embedded ? null : scheme.surface,
      child: SafeArea(
        top: !widget.embedded,
        left: !widget.embedded,
        right: !widget.embedded,
        bottom: false,
        child: ListView(
          primary: widget.embedded ? false : null,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(20, widget.embedded ? 12 : 24, 20, 24),
          children: [
            if (!widget.embedded) ...[
              const PageHeader(title: '外卖柜查询'),
              const SizedBox(height: 24),
            ],
            _input(scheme),
            for (final group in PickupGroup.values)
              for (final order in _results.keys)
                if ((_results[order]?.result?.group ?? PickupGroup.pending) ==
                    group)
                  _card(order),
            if (_error == null && _results.isEmpty && _history.isEmpty) ...[
              const SizedBox(height: 12),
              const _PickupEmptyCard(),
            ],
            if (_history.isNotEmpty) ...[
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.only(left: 3, bottom: 6),
                child: SectionLabel(
                  text: '历史订单',
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          '长按删除',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
                      TextButton(
                        onPressed: _loading ? null : _delete,
                        child: const Text('清空'),
                      ),
                    ],
                  ),
                ),
              ),
              if (current.isNotEmpty) _historyCard(current),
              if (collected.isNotEmpty) ...[
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    3,
                    current.isEmpty ? 0 : 18,
                    3,
                    10,
                  ),
                  child: Text(
                    '已取订单',
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
                _historyCard(collected),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
