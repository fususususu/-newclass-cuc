import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' as hashes;
import 'package:cryptography/cryptography.dart';
import 'package:http/http.dart' as http;

typedef Document = Map<String, dynamic>;

String syncDigest(Object value) =>
    hashes.sha256.convert(utf8.encode(jsonEncode(value))).toString();
String newDeviceId() {
  final r = Random.secure();
  return List.generate(
    16,
    (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

class SyncFailure implements Exception {
  final String message;
  final int status;
  const SyncFailure(this.message, [this.status = 0]);
  @override
  String toString() => message;
}

class SyncKeys {
  final String token, key;
  const SyncKeys(this.token, this.key);
  String get namespace => syncDigest(token);
  Future<String> seal(String scope, int version, Document data) async {
    final box = await AesGcm.with256bits().encrypt(
      utf8.encode(
        jsonEncode({'scope': scope, 'version': version, 'data': data}),
      ),
      secretKey: SecretKey(base64Decode(key)),
    );
    return '${base64Encode(box.nonce)}.${base64Encode([...box.cipherText, ...box.mac.bytes])}';
  }

  Future<Document> open(String scope, int version, String encoded) async {
    final fields = encoded.split('.');
    final bytes = base64Decode(fields.last);
    final i = bytes.length - 16;
    final plain = await AesGcm.with256bits().decrypt(
      SecretBox(
        bytes.sublist(0, i),
        nonce: base64Decode(fields.first),
        mac: Mac(bytes.sublist(i)),
      ),
      secretKey: SecretKey(base64Decode(key)),
    );
    final value = jsonDecode(utf8.decode(plain)) as Document;
    if (value['scope'] != scope || value['version'] != version) {
      throw const SyncFailure('版本与备份不匹配');
    }
    return value['data'] as Document;
  }
}

class SyncTransport {
  SyncTransport(
    this.endpoint,
    this.keys,
    this.device,
    this.platform, {
    http.Client? client,
  }) : client = client ?? http.Client();
  final Uri endpoint;
  final SyncKeys keys;
  final String device, platform;
  final http.Client client;
  void close() => client.close();
  Future<Document> request(String route, [Document? body]) async {
    if (endpoint.scheme != 'https' &&
        !['127.0.0.1', 'localhost'].contains(endpoint.host)) {
      throw const SyncFailure('云端地址无效');
    }
    final req =
        http.Request(
            body == null ? 'GET' : 'POST',
            endpoint.resolve('/v2/$route'),
          )
          ..followRedirects = false
          ..headers.addAll({
            'Authorization': 'Bearer ${keys.token}',
            'X-Device': device,
            'Content-Type': 'application/json',
          });
    if (body != null) req.bodyBytes = utf8.encode(jsonEncode(body));
    final res = await client
        .send(req)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200 && res.statusCode != 201) {
      final reason = switch (res.statusCode) {
        401 || 403 => '此设备未获授权或已被移除',
        409 => '有新版本，已保留本机修改',
        413 => '备份过大，已保留本机数据',
        429 => '请求过于频繁，请稍后再试',
        >= 500 || 408 => '云端暂不可用，请稍后重试',
        _ => '请求被拒绝，请检查客户端版本',
      };
      throw SyncFailure(
        '$reason（${res.statusCode} · ${res.headers["x-request-id"] ?? "-"}）',
        res.statusCode,
      );
    }
    return jsonDecode(utf8.decode(res.bodyBytes)) as Document;
  }

  Future<Document> register() =>
      request('devices', {'platform': platform.toLowerCase()});
  Future<Document> read(String scope, [int? version]) async {
    final r = await request(version == null ? scope : '$scope/$version');
    final v = r['version'] as int;
    if (version != null && version != v) throw const SyncFailure('历史版本已变化');
    return {
      'version': v,
      if (v > 0) 'data': await keys.open(scope, v, r['box'] as String),
    };
  }

  Future<int> publish(String scope, int base, Document data) async {
    final box = await keys.seal(scope, base + 1, data);
    final r = await request(scope, {'base': base, 'box': box});
    if (r['version'] != base + 1) throw const SyncFailure('写入版本不匹配');
    return base + 1;
  }
}

enum SyncAction { upload, download, conflict, same }

SyncAction chooseSync({
  required int base,
  required int latest,
  required String? previous,
  required String? local,
  required String? remote,
  required bool fresh,
}) {
  if (latest < base) throw const SyncFailure('云端版本倒退，已暂停写入');
  if (latest == 0 && local == null) return SyncAction.same;
  if (latest == 0) return SyncAction.upload;
  if (local == remote ||
      (base == latest && local != null && previous == local)) {
    return SyncAction.same;
  }
  if (base == 0) {
    // A new login invalidates the write base, but an unchanged digest in
    // this account/device namespace still proves there are no local edits.
    if (previous != null && local != null) {
      return previous == local ? SyncAction.download : SyncAction.conflict;
    }
    return fresh || local == null ? SyncAction.download : SyncAction.conflict;
  }
  if (latest == base &&
      previous != null &&
      local != null &&
      previous != local) {
    return SyncAction.upload;
  }
  if (latest > base && previous == local) return SyncAction.download;
  return SyncAction.conflict;
}
