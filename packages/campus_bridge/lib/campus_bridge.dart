import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

const backgroundChannel = MethodChannel('newclass/background');

Completer<void>? _tail;

/// Serialize only short read-modify-write operations. Never hold this over HTTP.
///
/// [waitTimeout] bounds how long to wait for the in-engine queue and the
/// native cross-engine lock. On timeout the write proceeds without the
/// lock instead of hanging: a stuck holder (background engine that never
/// releases, secure-storage/publish call that never returns) must not
/// freeze manual timetable sync for tens of seconds. Callers that need
/// strict serialization omit [waitTimeout] for the queue wait; the native
/// acquire is always bounded because another engine may die holding it.
Future<T> withCacheLock<T>(
  Future<T> Function() write, {
  Duration? waitTimeout,
}) async {
  final previous = _tail;
  final current = _tail = Completer<void>();
  if (previous != null) {
    if (waitTimeout == null) {
      await previous.future;
    } else {
      // 本地队列可抢占：前任迟迟不释放就跳过等待直接执行，
      // 手动同步开始阶段不得在锁上耗几十秒。
      await previous.future.timeout(waitTimeout, onTimeout: () {});
    }
  }
  try {
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) {
      return await write();
    }
    var acquired = false;
    try {
      // 跨引擎锁超时直接放弃该机制走本地流程：后台引擎被杀/
      // 挂起时原生锁可能永不释放，不能堵住前台同步。
      await backgroundChannel
          .invokeMethod<bool>('acquire')
          .timeout(waitTimeout ?? const Duration(seconds: 3));
      acquired = true;
    } on MissingPluginException {
      if (!Platform.isIOS) rethrow;
      return await write();
    } on TimeoutException {
      return await write();
    } on PlatformException catch (error) {
      // 跳过队列等待后与仍在执行的同引擎写入撞锁（busy）：
      // 本地流程继续，不把锁冲突甩给用户。
      if (error.code != 'busy') rethrow;
      return await write();
    }
    try {
      return await write();
    } finally {
      if (acquired) {
        // release 无界等待会让已完成的写入永不返回（保存课表
        // 超时截图）；超时/失败直接放弃，锁靠原生侧过期自愈。
        try {
          await backgroundChannel
              .invokeMethod<void>('release')
              .timeout(const Duration(seconds: 2));
        } catch (_) {}
      }
    }
  } finally {
    if (_tail == current) _tail = null;
    current.complete();
  }
}
