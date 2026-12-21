import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// 教务内网 HTTP 客户端：显式设置建连超时。
///
/// 默认 HttpClient 的 connectionTimeout 为 null（走系统默认，可长达数十秒），
/// 服务器 IP 不通时建连会长时间挂起；Future.timeout 只能放弃等待，
/// 底层 socket 仍在重试，多次同步会堆积。这里把建连上限压到 4 秒，
/// 空闲连接 5 秒回收。DNS 与读响应由 CookieSession 的请求总时限兜底。
http.Client createEduHttpClient() {
  final inner = HttpClient()
    ..connectionTimeout = const Duration(seconds: 4)
    ..idleTimeout = const Duration(seconds: 5);
  return IOClient(inner);
}
