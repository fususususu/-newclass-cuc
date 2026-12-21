import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/electricity_history.dart';
import '../../core/models/room_ref.dart';
import '../../core/ui/app_ui.dart';
import '../../core/storage/settings_store.dart';
import '../../data/electricity_api.dart';
import '../../data/electricity_service.dart';
import 'dorm_area.dart';
import 'widgets/electricity_history_card.dart';
import 'widgets/electricity_summary_card.dart';

class ElectricityScreen extends StatefulWidget {
  const ElectricityScreen({
    super.key,
    this.embedded = false,
    this.active = true,
  });

  final bool embedded;
  final bool active;

  @override
  State<ElectricityScreen> createState() => _ElectricityScreenState();
}

class _ElectricityScreenState extends State<ElectricityScreen>
    with WidgetsBindingObserver {
  late final SettingsStore _store;
  late final ElectricityService _service;
  bool _loading = false;
  bool _refreshPending = false;
  bool _buildingChoiceDeferred = false;
  ModalRoute<RoomRef>? _buildingSheet;
  String? _error;
  late String _lastRoomNo;

  @override
  void initState() {
    super.initState();
    _store = context.read<SettingsStore>();
    _service = context.read<ElectricityService>();
    _lastRoomNo = _store.roomNo;
    _store.addListener(_onStoreChanged);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refresh();
    });
  }

  @override
  void didUpdateWidget(covariant ElectricityScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active == oldWidget.active) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.active) {
        if (_buildingChoiceDeferred) _refresh();
      } else {
        final sheet = _buildingSheet;
        if (sheet != null && sheet.isActive) {
          _buildingChoiceDeferred = true;
          sheet.navigator?.removeRoute(sheet);
        }
      }
    });
  }

  void _onStoreChanged() {
    if (!mounted) return;
    if (_store.roomNo != _lastRoomNo) {
      _lastRoomNo = _store.roomNo;
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _refresh();
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      _refresh();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _store.removeListener(_onStoreChanged);
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_loading) {
      _refreshPending = true;
      return;
    }
    _buildingChoiceDeferred = false;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await _service.refresh();
    } on AmbiguousRoomException catch (error) {
      await _chooseBuilding(error);
    } on ElectricityNetworkException catch (error) {
      // 协和电量尚未接入时静默，不在打开页面时弹报错横幅。
      if (mounted && !error.message.contains('尚未适配')) {
        setState(() => _error = error.message);
      }
    } on ElectricityException catch (error) {
      if (mounted && !error.message.contains('尚未适配')) {
        setState(() => _error = error.message);
      }
    } catch (_) {
      if (mounted) setState(() => _error = '查询失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _loading = false);
      if (_refreshPending && mounted) {
        _refreshPending = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _refresh();
        });
      }
    }
  }

  Future<void> _chooseBuilding(AmbiguousRoomException error) async {
    if (!mounted) return;
    if (!widget.active) {
      _buildingChoiceDeferred = true;
      return;
    }
    final selected = await showModalBottomSheet<RoomRef>(
      context: context,
      builder: (sheetContext) {
        _buildingSheet = ModalRoute.of<RoomRef>(sheetContext);
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    '选择楼栋',
                    style: Theme.of(sheetContext).textTheme.titleLarge,
                  ),
                ),
                const SizedBox(height: 8),
                for (final room in error.candidates)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    title: Text(room.buildName),
                    subtitle: Text(
                      [
                        room.floorName,
                        room.roomName,
                      ].where((part) => part.isNotEmpty).join(' · '),
                    ),
                    leading: CircleAvatar(
                      backgroundColor: Theme.of(sheetContext)
                          .colorScheme
                          .primaryContainer,
                      child: const Icon(Icons.apartment_rounded),
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.of(sheetContext).pop(room),
                  ),
              ],
            ),
          ),
        );
      },
    );
    _buildingSheet = null;
    if (selected == null || !mounted || !widget.active) return;
    try {
      await _service.selectRoom(selected);
    } on ElectricityException catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cached = context.watch<SettingsStore>().electricityHistory;
    final room = _store.resolvedRoom ?? _store.balance?.room;
    final key = ElectricityHistory.keyFor(room);
    final balance = ElectricityHistory.keyFor(_store.balance?.room) == key
        ? _store.balance
        : null;
    final history = cached.roomKey == key ? cached : const ElectricityHistory();
    final now = DateTime.now();
    final queried = history.lastQueriedAt ?? balance?.fetchedAt.toLocal();
    final changed = history.lastChangedAt;
    String time(DateTime at) =>
        DateFormat(DateUtils.isSameDay(at, now) ? 'HH:mm' : 'yyyy-MM-dd HH:mm')
            .format(at);

    return Material(
      type: widget.embedded ? MaterialType.transparency : MaterialType.canvas,
      color: widget.embedded ? null : scheme.surface,
      child: SafeArea(
        top: !widget.embedded,
        left: !widget.embedded,
        right: !widget.embedded,
        bottom: false,
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            primary: widget.embedded ? false : null,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(20, widget.embedded ? 12 : 24, 20, 24),
            children: [
              if (!widget.embedded) ...[
                const PageHeader(title: '寝室电费'),
                const SizedBox(height: 20),
              ],
              const DormSelector(),
              const SizedBox(height: 12),
              DormAreaInfoCard(
                title: DormAreaText.electricityTitle(
                  context.watch<SettingsStore>().dormArea,
                  context.watch<SettingsStore>().dormBuilding,
                ),
                lines: DormAreaText.electricityLines(
                  context.watch<SettingsStore>().dormArea,
                ),
                icon: Icons.bolt_rounded,
              ),
              const SizedBox(height: 12),
              ElectricitySummaryCard(
                balance: balance,
                room: room,
                roomLabel: _store.roomNo.isEmpty
                    ? '未设置房间'
                    : '房间 ${_store.roomNo}',
                updatedLabel: queried == null
                    ? ''
                    : '最近查询  ${time(queried)}\n最近发现变化  ${changed == null ? '暂无' : time(changed)}',
                loading: _loading,
                onRefresh: _refresh,
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Material(
                  color: scheme.errorContainer,
                  borderRadius: BorderRadius.circular(18),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
                    child: Row(
                      children: [
                        Icon(
                          Icons.error_outline_rounded,
                          size: 18,
                          color: scheme.onErrorContainer,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _error!,
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(color: scheme.onErrorContainer),
                          ),
                        ),
                        TextButton(
                          onPressed: _refresh,
                          style: TextButton.styleFrom(
                            foregroundColor: scheme.onErrorContainer,
                          ),
                          child: const Text('重试'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              if (queried != null) ...[
                const SizedBox(height: 12),
                ElectricityHistoryCard(
                  key: ValueKey(key),
                  history: history,
                  now: now,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
