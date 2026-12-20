import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../data/update_service.dart';

/// A snapshot of the native job. No subscription owns the work or its lifetime.
class UpdateDownload {
  const UpdateDownload(
    this.info,
    this.state,
    this.received,
    this.speed,
    this.host,
    this.error,
    this.route, {
    this.archiveError,
    this.installAttempted = false,
  });

  final UpdateInfo info;
  final String state;
  final int received;
  final int speed;
  final String host;
  final String error;
  final UpdateRoute route;
  final String? archiveError;
  final bool installAttempted;

  bool get identityConflict =>
      archiveError == 'SIGNERS_DIFFER' || archiveError == 'PACKAGE';
  bool get active =>
      const {'queued', 'downloading', 'retrying', 'verifying'}.contains(state);
  bool get ready => state == 'ready';
  double get progress => (received / info.size).clamp(0, 1);
  int? get remainingSeconds => speed > 0 && received < info.size
      ? ((info.size - received) / speed).ceil()
      : null;

  factory UpdateDownload.fromMap(Map<String, dynamic> map) => UpdateDownload(
    UpdateInfo.fromJson(map),
    map['state'] as String,
    map['received'] as int? ?? 0,
    map['speed'] as int? ?? 0,
    map['host'] as String? ?? '',
    map['error'] as String? ?? '',
    UpdateRoute.parse(map['route'] as String?),
    archiveError: map['archiveError'] as String?,
    installAttempted: map['installAttempted'] == true,
  );
}

abstract final class ApkInstaller {
  static const _channel = MethodChannel('newclass/native');
  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<UpdateDownload?> status() async {
    if (!supported) return null;
    try {
      final map = await _channel.invokeMapMethod<String, dynamic>(
        'updateStatus',
      );
      if (map == null || map.isEmpty) return null;
      return UpdateDownload.fromMap(map);
    } on MissingPluginException {
      return null;
    }
  }

  static Future<void> _invoke(String name, [Map<String, dynamic>? args]) async {
    if (!supported) throw const UpdateException('当前设备不支持应用内安装');
    try {
      await _channel.invokeMethod<void>(name, args);
    } on PlatformException catch (e) {
      throw UpdateException(e.message ?? '更新操作失败');
    }
  }

  static Future<void> start(UpdateInfo info, UpdateRoute route) =>
      _invoke('startUpdate', {
        'versionName': info.versionName,
        'versionCode': info.versionCode,
        'sha256': info.sha256,
        'size': info.size,
        'apk': info.apk,
        'route': route.host,
      });
  static Future<void> cancel(UpdateInfo info) =>
      _invoke('cancelUpdate', {'sha256': info.sha256});

  /// Completion only acknowledges that Android opened the installer.
  static Future<void> install(UpdateInfo info) =>
      _invoke('installApk', {'sha256': info.sha256});

  static Future<void> openWebsite() => _invoke('openUpdateWebsite');

  static Future<bool> isInstalled(UpdateInfo info) async {
    final service = UpdateService();
    try {
      final current = await service.currentVersion();
      if (current.code <= 0) throw const UpdateException('无法读取当前应用版本');
      return current.code > info.versionCode ||
          (current.code == info.versionCode &&
              current.name == info.versionName);
    } finally {
      service.close();
    }
  }

  static Future<({int total, int expired, bool active})> cacheInfo() async {
    final data = await _channel.invokeMapMethod<String, dynamic>(
      'updateCacheInfo',
    );
    final total = data?['total'];
    final expired = data?['expired'];
    final active = data?['active'];
    if (total is! int ||
        total < 0 ||
        expired is! int ||
        expired < 0 ||
        expired > total ||
        active is! bool) {
      throw const UpdateException('无法读取更新缓存');
    }
    return (total: total, expired: active ? 0 : expired, active: active);
  }

  static Future<void> clear({bool expiredOnly = false}) =>
      _invoke('clearUpdate', expiredOnly ? {'expiredOnly': true} : null);
}
