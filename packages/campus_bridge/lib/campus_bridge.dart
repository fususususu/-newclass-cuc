import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' show Random;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

const backgroundChannel = MethodChannel('newclass/background');

Completer<void>? _tail;
int _tokenSeed = Random().nextInt(1 << 30);

/// Serialize only short read-modify-write operations. Never hold this over HTTP.
///
/// [waitTimeout] bounds how long to wait for the in-engine queue and the
/// native cross-engine lock. On timeout the write proceeds without the
/// lock instead of hanging: a stuck holder (background engine that never
/// releases, secure-storage/publish call that never returns) must not
/// freeze manual timetable sync for tens of seconds. Callers that need
/// strict serialization omit [waitTimeout] for the queue wait; the native
/// acquire is always bounded because another engine may die holding it.
///
/// Every acquire carries a unique token. On timeout Dart sends
/// `cancelAcquire` with that token so the native queue drops the abandoned
/// entry instead of granting the lock to it later (poisoned lock: granted
/// to a waiter that already gave up, then held forever). The native side
/// also expires a granted lease after 15s and only honours `release` from
/// the token that owns the lock.
Future<T> withCacheLock<T>(
  Future<T> Function() write, {
  Duration? waitTimeout,
}) async {
  final previous = _tail;
  final current = _tail = Completer<void>();
  // waitTimeout 是本地队列+跨引擎锁的总等待预算，不是各给一份：
  // 此前队列 2 秒+原生 2 秒叠加，正好耗尽手动同步 claim 的
  // 4 秒外层超时，锁内写入还没开始就报「本地锁等待超时」。
  final waitWatch = Stopwatch()..start();
  if (previous != null) {
    if (waitTimeout == null) {
      await previous.future;
    } else {
      // 本地队列可抢占：前任迟迟不释放就跳过等待直接执行，
      // 手动同步开始阶段不得在锁上耗几十秒。
      await previous.future.timeout(waitTimeout, onTimeout: () {});
    }
  }
  Duration nativeBudget() {
    if (waitTimeout == null) return const Duration(seconds: 3);
    final left = waitTimeout - waitWatch.elapsed;
    return left > const Duration(milliseconds: 200)
        ? left
        : const Duration(milliseconds: 200);
  }
  try {
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) {
      return await write();
    }
    final token = ++_tokenSeed;
    var acquired = false;
    try {
      // 跨引擎锁超时直接放弃该机制走本地流程：后台引擎被杀/
      // 挂起时原生锁可能永不释放，不能堵住前台同步。
      final granted = await backgroundChannel
          .invokeMethod<bool>('acquire', token)
          .timeout(nativeBudget());
      // 按返回值判断是否真拿到锁：取消/过期时原生回 false，
      // 不能把 false 当已持锁（之后 release 还会误放别人的锁）。
      acquired = granted == true;
    } on MissingPluginException {
      if (!Platform.isIOS) rethrow;
      return await write();
    } on TimeoutException {
      // 撤销排队中的 acquire，避免前任 release 时锁被授予已
      // 放弃的等待者而永久占用（锁毒化）。取消本身有界且
      // 失败忽略：原生还有 15 秒租约过期兜底。
      unawaited(
        backgroundChannel
            .invokeMethod<void>('cancelAcquire', token)
            .timeout(const Duration(seconds: 2))
            .catchError((_) {}),
      );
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
        // 超时截图）；超时/失败直接放弃，锁靠原生租约过期自愈。
        // 带 token 释放：租约已过期转手时不误放新持有者的锁。
        try {
          await backgroundChannel
              .invokeMethod<void>('release', token)
              .timeout(const Duration(seconds: 2));
        } catch (_) {}
      }
    }
  } finally {
    if (_tail == current) _tail = null;
    current.complete();
  }
}
