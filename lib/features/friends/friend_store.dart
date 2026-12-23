import 'dart:async';
import 'dart:convert';

import 'package:campus_bridge/campus_bridge.dart';
import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/storage/settings_store.dart';
import 'friend_plan.dart';

const friendColors = [
  0xff2770cb,
  0xffac4a79,
  0xff008573,
  0xffb25214,
  0xff7755b9,
  0xff60812e,
  0xffbd3939,
  0xff147b9c,
];
const _invalid = FormatException('好友记录无效，请检查备份');

class FriendCopy {
  FriendCopy(this.name, this.color, this.document)
    : plan = FriendPlan.decode(document) {
    if (!validName(name) || !friendColors.contains(color)) throw _invalid;
  }
  final String name;
  final int color;
  final String document;
  final FriendPlan plan;

  static bool validName(String name) =>
      name.trim() == name &&
      name.isNotEmpty &&
      name != '我' &&
      name.length <= 40 &&
      !RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]').hasMatch(name);

  Map<String, Object> toJson() => {
    'name': name,
    'color': color,
    'document': document,
  };

  static FriendCopy _read(Object? row) {
    if (row
        case {
          'name': String name,
          'color': int color,
          'document': String document,
        }
        when row.length == 3) {
      return FriendCopy(name, color, document);
    }
    throw _invalid;
  }
}

/// A page-scoped snapshot. Reject stale edits after account changes or restores.
class FriendStore {
  FriendStore(this.settings)
    : key = keyFor(settings.account),
      revision = settings.revision;
  final SettingsStore settings;
  final String key;
  final int revision;
  bool get current =>
      settings.isConfigured &&
      revision == settings.revision &&
      key == keyFor(settings.account);
  String? _snapshot;
  bool _loaded = false;
  static const limit = 32;
  static const _maxBytes = 4 * 1024 * 1024;

  static String keyFor(String account) =>
      'friends.v1.${sha256.convert(utf8.encode(account.trim()))}';

  static List<FriendCopy> decode(String raw) {
    if (raw.length > _maxBytes || utf8.encode(raw).length > _maxBytes) {
      throw _invalid;
    }
    final rows = jsonDecode(raw);
    if (rows is! List || rows.length > limit) throw _invalid;
    final friends = rows.map(FriendCopy._read).toList();
    if (friends.map((e) => e.name).toSet().length != friends.length) {
      throw _invalid;
    }
    return friends;
  }

  Future<SharedPreferences> _prefs() async {
    final prefs = await SharedPreferences.getInstance().timeout(
      const Duration(seconds: 3),
    );
    // reload 无超时时平台通道挂起会让好友页永久转圈。
    await prefs.reload().timeout(const Duration(seconds: 3));
    if (!current) throw StateError('账号已更改');
    return prefs;
  }

  // 锁等待可抢占：此前无 waitTimeout 时排在挂起的后台写入
  // 后面无界等待，好友课表加载半天进不去。2 秒跳过直接读。
  Future<List<FriendCopy>> load() => withCacheLock(
    () async {
      final prefs = await _prefs();
      final saved = prefs.getString(key);
      final items = decode(saved ?? '[]');
      _snapshot = saved;
      _loaded = true;
      return items;
    },
    waitTimeout: const Duration(seconds: 2),
  ).timeout(const Duration(seconds: 8));

  Future<void> save(List<FriendCopy> items) {
    final previous = _snapshot;
    final next = jsonEncode(items);
    return withCacheLock(
      () async {
        final prefs = await _prefs();
        if (!_loaded || previous != prefs.getString(key)) {
          throw StateError('好友记录已更新');
        }
        if (items.length > limit || utf8.encode(next).length > _maxBytes) {
          throw const FormatException('好友课表已满，请先删除旧副本');
        }
        if (items.map((e) => e.name).toSet().length != items.length) {
          throw const FormatException('好友备注重复，请换一个备注');
        }
        if (!await prefs.setString(key, next)) throw StateError('写入失败');
        _snapshot = next;
      },
      waitTimeout: const Duration(seconds: 2),
    ).timeout(const Duration(seconds: 8));
  }
}
