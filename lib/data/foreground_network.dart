import 'dart:async';

/// 前台关键网络（课表同步）优先闸门。
///
/// 后台任务（通知附件预下载等）开始每个请求前先 [waitIdle]，
/// 课表同步进行中时让路，避免抢带宽/连接导致同步超时、界面卡顿。
abstract final class ForegroundNetwork {
  static var _busy = 0;

  static bool get isBusy => _busy > 0;

  static void begin() => _busy++;

  static void end() {
    if (_busy > 0) _busy--;
  }

  /// 等前台关键网络空闲；[cancelled] 返回 true 时提前放弃等待。
  static Future<bool> waitIdle({
    bool Function()? cancelled,
    Duration poll = const Duration(milliseconds: 500),
  }) async {
    while (isBusy) {
      if (cancelled?.call() ?? false) return false;
      await Future<void>.delayed(poll);
    }
    return !(cancelled?.call() ?? false);
  }
}
