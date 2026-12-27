import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../features/notices/notices.dart';
import 'foreground_network.dart';

/// 只访问协和公开站，不读教务凭据、教务 Cookie、学号或个人匹配结果。
bool officialUri(Uri uri) =>
    uri.scheme == 'https' &&
    uri.host == 'cuc.fjnu.edu.cn' &&
    uri.userInfo.isEmpty &&
    uri.port == 443;

class OfficialFailure implements Exception {
  const OfficialFailure(this.id, this.reason, {this.retryable = false});
  final String id, reason;
  final bool retryable;
  @override
  String toString() => '[$id] $reason';
}

typedef OfficialResult = ({Uint8List? bytes, Map<String, dynamic> meta});

class OfficialRequests {
  OfficialRequests(
    this.client, {
    this.timeout = noticeRequestTimeout,
    this.backoff = const Duration(milliseconds: 800),
  });
  final http.Client client;
  final Duration timeout, backoff;
  final _clock = Stopwatch()..start();
  int _seq = 0;
  final _prefix = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  final List<String> diagnostics = [];
  final _cancel = Completer<void>();
  bool get cancelled => _cancel.isCompleted;
  void cancel() {
    if (!cancelled) _cancel.complete();
  }

  Future<OfficialResult> fetch(
    String url, {
    Map<String, dynamic> previous = const {},
    int limit = 1500 * 1024,
    bool head = false,
  }) async {
    final uri = Uri.tryParse(url);
    final id = '$_prefix-${++_seq}';
    if (uri == null || !officialUri(uri)) throw OfficialFailure(id, '非官方地址');
    for (int attempt = 1; attempt <= 2; attempt++) {
      final start = _clock.elapsed;
      final idle = await ForegroundNetwork.waitIdle(
        cancelled: () => cancelled || _clock.elapsed - start >= timeout,
      );
      if (!idle || cancelled) throw OfficialFailure(id, '已取消或课表同步中');
      final abort = Completer<void>();
      try {
        return await _read(
          uri,
          head,
          abort.future,
          previous,
          limit,
          id,
        ).timeout(timeout);
      } catch (error) {
        if (!abort.isCompleted) abort.complete();
        if (cancelled) throw OfficialFailure(id, '已取消');
        final kind = classifyNoticeError(error).kind;
        final failure = error is OfficialFailure
            ? error
            : OfficialFailure(
                id,
                kind == NoticeErrorKind.timeout ? '官网超时' : '官网请求失败',
                retryable:
                    kind == NoticeErrorKind.connect ||
                    kind == NoticeErrorKind.timeout,
              );
        diagnostics.add('$failure · 第 $attempt 次');
        if (!failure.retryable || attempt >= 2) throw failure;
        await Future.any([
          Future<void>.delayed(
            Duration(milliseconds: backoff.inMilliseconds.clamp(100, 2000)),
          ),
          _cancel.future,
        ]);
      }
    }
    throw OfficialFailure(id, '达到请求次数上限');
  }

  Future<OfficialResult> _read(
    Uri uri,
    bool head,
    Future<void> abort,
    Map<String, dynamic> old,
    int limit,
    String id,
  ) async {
    final request =
        http.AbortableRequest(
            head ? 'HEAD' : 'GET',
            uri,
            abortTrigger: Future.any([abort, _cancel.future]),
          )
          ..followRedirects = false
          ..headers.addAll({
            'User-Agent': 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/120.0.0.0 Mobile Safari/537.36',
            'Referer': 'https://cuc.fjnu.edu.cn/',
            if (old['etag'] != null) 'If-None-Match': old['etag'],
            if (old['modified'] != null) 'If-Modified-Since': old['modified'],
          });
    final response = await client.send(request);
    final status = response.statusCode;
    if (status == 304 && old['hash'] != null) {
      await response.stream.listen(null).cancel();
      return (bytes: null, meta: old);
    }
    final size = response.contentLength;
    if (status != 200 || size != null && size > limit) {
      await response.stream.listen(null).cancel();
      if (status != 200) {
        throw OfficialFailure(
          id,
          '官网 HTTP $status',
          retryable:
              status == 408 ||
              status == 429 ||
              status == 500 ||
              status == 502 ||
              status == 503 ||
              status == 504,
        );
      }
      throw OfficialFailure(id, '附件过大');
    }
    final modified = response.headers['last-modified'];
    final meta = <String, dynamic>{
      'etag': ?response.headers['etag'],
      // 部分学校文件服务统一返回 1970-01-01，不能当作可靠版本。
      if (modified != null && !modified.contains('1970')) 'modified': modified,
      'size': ?size,
    };
    if (head) {
      await response.stream.listen(null).cancel();
      return (bytes: null, meta: meta);
    }
    final buffer = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (cancelled) throw OfficialFailure(id, '已取消');
      if (buffer.length + chunk.length > limit) {
        throw OfficialFailure(id, '内容超过限制');
      }
      buffer.add(chunk);
    }
    final bytes = buffer.takeBytes();
    if (bytes.isEmpty ||
        (size != null &&
            size != bytes.length &&
            response.headers['content-encoding'] == null)) {
      throw OfficialFailure(id, '官网返回内容为空或不完整', retryable: true);
    }
    final hash = sha256.convert(bytes).toString();
    meta['hash'] = hash;
    meta['size'] = bytes.length;
    return (bytes: old['hash'] == hash ? null : bytes, meta: meta);
  }
}
