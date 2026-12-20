import '../core/models/electricity_balance.dart';
import '../core/models/electricity_history.dart';
import '../core/models/room_ref.dart';
import '../core/storage/settings_store.dart';
import '../core/widgets/widget_data.dart';
import 'electricity_api.dart';

class ElectricityBusyException extends ElectricityException {
  const ElectricityBusyException() : super('电量正在查询，请稍后查看');
}

class ElectricityService {
  ElectricityService({
    required this.api,
    required this.store,
    required this.widgets,
  });

  final ElectricityApi api;
  final SettingsStore store;
  final WidgetPublisher widgets;

  final _pending = <(int, String, String?), Future<ElectricityBalance>>{};

  (int, String, String?) get _scope => (
    store.revision,
    store.roomNo,
    ElectricityHistory.keyFor(store.resolvedRoom),
  );

  Future<ElectricityBalance> refresh() => _start();

  Future<ElectricityBalance> refreshWorker(Future<void> Function() onStart) =>
      _start(onStart: onStart);

  Future<ElectricityBalance> _start({
    Future<void> Function()? onStart,
    bool selected = false,
  }) {
    final key = _scope;
    final pending = _pending[key];
    if (pending != null) return pending;
    late final Future<ElectricityBalance> result;
    result = _refresh(key.$1, selected, onStart, () {
      // The lookup can resolve a previously unknown room mid-request.
      _pending[_scope] = result;
    }).whenComplete(() => _pending.removeWhere((_, f) => identical(f, result)));
    return _pending[key] = result;
  }

  Future<ElectricityBalance> _refresh(
    int revision,
    bool selected,
    Future<void> Function()? onStart,
    void Function() resolved,
  ) async {
    final lease = await store.claimRefresh(
      schedule: false,
      expectedRevision: revision,
    );
    if (lease == null) {
      await store.reloadCaches();
      throw const ElectricityBusyException();
    }
    try {
      await onStart?.call();
      final cached = _validCachedRoom();
      if (cached != null) {
        try {
          return await _queryAndStore(cached, lease);
        } on ElectricityApiException {
          if (selected || !await store.ownsRefresh(lease)) rethrow;
          // Cached ids can go stale. Only retry if the lookup finds new ids.
        }
      }
      final room = await _resolveRoom(lease);
      resolved();
      if (cached != null &&
          ElectricityHistory.keyFor(cached) ==
              ElectricityHistory.keyFor(room)) {
        throw const ElectricityApiException('电量服务暂时不可用，请稍后重试');
      }
      return await _queryAndStore(room, lease);
    } on ElectricityException {
      await store.reportRefreshError(lease, widgets);
      rethrow;
    } finally {
      await store.releaseRefresh(lease);
    }
  }

  Future<ElectricityBalance> selectRoom(RoomRef room) async {
    final revision = store.revision;
    if (store.roomNo != room.roomNo ||
        !await store.setResolvedRoom(room, expectedRevision: revision) ||
        revision != store.revision) {
      throw const ElectricityException('账号或房间号已更改');
    }
    return _start(selected: true);
  }

  RoomRef? _validCachedRoom() {
    final room = store.resolvedRoom;
    if (room == null) return null;
    return room.roomNo == store.roomNo ? room : null;
  }

  Future<RoomRef> _resolveRoom(RefreshLease lease) async {
    if (!store.hasValidRoom) {
      throw const ElectricityApiException('请先设置房间号');
    }
    final previous = store.resolvedRoom;
    final room = await api.findRoom(store.roomNo);
    if (store.roomNo != room.roomNo) {
      throw const ElectricityException('房间号已更改');
    }
    if (!await store.setResolvedRoom(
      room,
      selected: false,
      expected: previous,
      lease: lease,
    )) {
      throw const ElectricityException('房间已更改');
    }
    return room;
  }

  Future<ElectricityBalance> _queryAndStore(
    RoomRef room,
    RefreshLease lease,
  ) async {
    final started = DateTime.now();
    final balance = await api.queryBalance(room);
    if (store.roomNo != room.roomNo) {
      throw const ElectricityException('房间号已更改');
    }
    if (!await store.setBalance(
      balance,
      requestedAt: started,
      lease: lease,
      publisher: widgets,
    )) {
      await store.reloadCaches();
      throw const ElectricityException('读数无效或已过期');
    }
    return balance;
  }
}
