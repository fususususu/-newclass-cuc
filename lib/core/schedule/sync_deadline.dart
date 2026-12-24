import 'dart:async';

/// 用户主动取消同步。
class SyncCancelledException implements Exception {
  const SyncCancelledException();

  @override
  String toString() => '已取消同步';
}

/// 同步全程硬性总超时（不含用户手动输入验证码的等待时间）。
const syncTotalTimeout = Duration(seconds: 120);

/// 给任意同步阶段套上总时限与取消信号。
///
/// 超时抛 [TimeoutException]，取消抛 [SyncCancelledException]；
/// 被放弃的底层 Future 若之后报错会被吞掉，不产生未处理异常。
/// 注意：这只是让等待方及时脱身，底层请求靠各阶段自身的超时收尾，
/// 调用方应在 finally 中关闭会话以中断连接。
Future<T> guardSync<T>(
  Future<T> future, {
  required DateTime deadline,
  required Future<void> cancelSignal,
  DateTime Function() clock = DateTime.now,
}) {
  final completer = Completer<T>();
  Timer? timeout;
  var settled = false;
  void settle(void Function() complete) {
    if (settled) return;
    settled = true;
    timeout?.cancel();
    complete();
  }

  future.then(
    (value) => settle(() => completer.complete(value)),
    onError: (Object error, StackTrace stack) =>
        settle(() => completer.completeError(error, stack)),
  );
  cancelSignal.then(
    (_) =>
        settle(() => completer.completeError(const SyncCancelledException())),
  );
  final remaining = deadline.difference(clock());
  if (remaining <= Duration.zero) {
    settle(
      () => completer.completeError(
        TimeoutException('sync deadline', syncTotalTimeout),
      ),
    );
  } else {
    timeout = Timer(
      remaining,
      () => settle(
        () => completer.completeError(
          TimeoutException('sync deadline', syncTotalTimeout),
        ),
      ),
    );
  }
  return completer.future;
}
