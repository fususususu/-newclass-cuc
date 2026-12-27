import 'dart:async';
import 'dart:isolate';

/// 只传可序列化参数与顶层函数，不让解析任务持有页面或网络客户端。
/// 超时立即停止子 Isolate，避免仅超时 Future 后大文件仍在后台堆积。
Future<R> studentJob<A, R>(
  R Function(A) work,
  A input, {
  Duration timeout = const Duration(seconds: 12),
}) async {
  final port = ReceivePort();
  Isolate? worker;
  try {
    worker = await Isolate.spawn(
      _run<A, R>,
      (port.sendPort, work, input),
      onError: port.sendPort,
      onExit: port.sendPort,
      errorsAreFatal: true,
      debugName: 'campus-local',
    );
    final result = await port.first.timeout(timeout);
    if (result is (bool, R) && result.$1) return result.$2;
    throw const FormatException('本地处理失败，已保留原数据');
  } finally {
    worker?.kill(priority: Isolate.immediate);
    port.close();
  }
}

void _run<A, R>((SendPort, R Function(A), A) message) {
  try {
    message.$1.send((true, message.$2(message.$3)));
  } catch (_) {
    // 解析器异常可能包含单元格内容，避免跨进程传播。
    message.$1.send(false);
  }
}
