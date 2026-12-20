import 'dart:convert';

import 'package:campus_bridge/campus_bridge.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/storage/settings_store.dart';
import 'pickup_api.dart';

enum PickupGroup {
  available,
  pending,
  collected;

  static PickupGroup of(int? saved, bool elsewhere) {
    if (elsewhere || saved == 0) return available;
    if (saved == 1) return collected;
    return pending;
  }
}

extension PickupGroupForResult on PickupResult {
  PickupGroup get group => PickupGroup.of(saved, isElsewhere);
}

String pickupOrderTail(String order) =>
    order.length <= 6 ? order : order.substring(order.length - 6);

class PickupHistoryEntry {
  const PickupHistoryEntry({
    required this.orderSn,
    required this.cabinetName,
    required this.box,
    required this.pickupCode,
    required this.saved,
    required this.otherCabinet,
    required this.queriedAt,
  });

  final String orderSn;
  final String cabinetName;
  final String box;
  final String pickupCode;
  final int? saved;
  final String otherCabinet;
  final DateTime queriedAt;

  bool get isElsewhere => otherCabinet.isNotEmpty;

  String get title {
    if (isElsewhere) return otherCabinet;
    return cabinetName.isEmpty ? '取餐柜' : cabinetName;
  }

  String get statusLabel {
    if (isElsewhere) return '其他柜机';
    if (saved == 1) return '已取走';
    if (saved == 0) return '在柜中';
    return '状态未知';
  }

  PickupGroup get group => PickupGroup.of(saved, isElsewhere);
  String get orderTail => pickupOrderTail(orderSn);

  factory PickupHistoryEntry.fromJson(Map<String, dynamic> json) {
    final orderSn = '${json['orderSn'] ?? ''}'.trim();
    if (!RegExp(r'^\d{6,32}$').hasMatch(orderSn)) {
      throw const FormatException('invalid order number');
    }
    final savedRaw = json['saved'];
    final saved = savedRaw is num
        ? savedRaw.toInt()
        : int.tryParse('${savedRaw ?? ''}');
    return PickupHistoryEntry(
      orderSn: orderSn,
      cabinetName: '${json['cabinetName'] ?? ''}'.trim(),
      box: '${json['box'] ?? ''}'.trim(),
      pickupCode: '${json['pickupCode'] ?? ''}'.trim(),
      saved: saved,
      otherCabinet: '${json['otherCabinet'] ?? ''}'.trim(),
      queriedAt:
          DateTime.tryParse('${json['queriedAt'] ?? ''}') ?? DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
    'orderSn': orderSn,
    'cabinetName': cabinetName,
    'box': box,
    'pickupCode': pickupCode,
    'saved': saved,
    'otherCabinet': otherCabinet,
    'queriedAt': queriedAt.toIso8601String(),
  };
}

typedef PickupOwner = ({String suffix, int revision});
typedef PickupStore = ({SharedPreferences prefs, PickupOwner owner});

// Resolve the identity under the same cache lock as SettingsStore.
Future<T?> withPickupStore<T>(
  Future<T> Function(PickupStore store) action, {
  PickupOwner? expected,
}) => withCacheLock(() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  var owner = _legacyOwner;
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
    // Unowned legacy keys cannot safely be attributed to the current account.
    // A locked Keychain must not cause a fallback to those keys either.
    try {
      final account = (await SecureCredentialStore().readAccount())?.trim();
      if (account == null || account.isEmpty) return null;
      owner = (
        suffix: '.${sha256.convert(utf8.encode(account))}',
        revision: prefs.getInt('settings.identity_revision') ?? 0,
      );
    } catch (_) {
      return null;
    }
  }
  if (expected != null && expected != owner) return null;
  return action((prefs: prefs, owner: owner));
});

const _legacyOwner = (suffix: '', revision: 0);

Future<PickupOwner?> currentPickupOwner() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
    return _legacyOwner;
  }
  return withPickupStore((store) async => store.owner);
}

class PickupHistoryStore {
  static const key = 'pickup_history';
  static const lastOrderKey = 'pickup_order_sn';
  static const limit = 10;

  String _key(PickupStore store) => '$key${store.owner.suffix}';
  String _last(PickupStore store) => '$lastOrderKey${store.owner.suffix}';

  Future<List<PickupHistoryEntry>> load() async =>
      await withPickupStore((store) async => readLocked(store)) ?? const [];

  String lastLocked(PickupStore store) =>
      store.prefs.getString(_last(store)) ?? '';

  List<PickupHistoryEntry> readLocked(PickupStore store) {
    try {
      final decoded = jsonDecode(store.prefs.getString(_key(store)) ?? '[]');
      if (decoded is! List) return const [];
      final entries = <PickupHistoryEntry>[];
      for (final item in decoded.whereType<Map<String, dynamic>>()) {
        try {
          entries.add(PickupHistoryEntry.fromJson(item));
        } on FormatException {
          // Keep the other entries if a record was damaged.
        }
      }
      entries.sort((a, b) => b.queriedAt.compareTo(a.queriedAt));
      final seen = <String>{};
      return entries.where((e) => seen.add(e.orderSn)).take(limit).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<PickupHistoryEntry>> add(
    PickupResult result, {
    DateTime? at,
    PickupOwner? expected,
  }) async =>
      await withPickupStore(
        (store) => _addLocked(store, result, at: at),
        expected: expected,
      ) ??
      const [];

  Future<List<PickupHistoryEntry>> _addLocked(
    PickupStore store,
    PickupResult result, {
    DateTime? at,
  }) async {
    final entry = PickupHistoryEntry(
      orderSn: result.orderSn,
      cabinetName: result.cabinet?.name ?? '',
      box: result.cabinet?.box ?? '',
      pickupCode: result.pickupCode,
      saved: result.saved,
      otherCabinet: result.otherCabinet,
      queriedAt: at ?? DateTime.now(),
    );
    final next = [
      entry,
      ...readLocked(store).where((item) => item.orderSn != result.orderSn),
    ].take(limit).toList();
    await store.prefs.setString(_key(store), jsonEncode(next));
    await store.prefs.setString(_last(store), result.orderSn);
    return next;
  }

  Future<void> remove(String orderSn, {PickupOwner? expected}) =>
      withPickupStore((store) async {
        final next = readLocked(store)
            .where((entry) => entry.orderSn != orderSn)
            .toList();
        await store.prefs.setString(_key(store), jsonEncode(next));
        if (store.prefs.getString(_last(store)) == orderSn) {
          await store.prefs.remove(_last(store));
        }
      }, expected: expected);

  Future<void> clear({PickupOwner? expected}) => withPickupStore((store) async {
    await store.prefs.remove(_key(store));
    await store.prefs.remove(_last(store));
  }, expected: expected);
}
