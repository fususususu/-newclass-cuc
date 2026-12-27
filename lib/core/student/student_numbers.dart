import 'dart:convert';

import 'package:crypto/crypto.dart';

/// 原始名单只在解析时存在。安装专用密钥来自安全存储，缓存只保留不可逆
/// 的比对标记。展示层、诊断、分享和普通通知缓存一律进一步去掉标记。
class StudentNumbers {
  StudentNumbers(List<int> key) : _mac = Hmac(sha256, key);
  final Hmac _mac;
  static final _id = RegExp(r'[A-Za-z]?[0-9]{8,}');
  static final _token = RegExp(r'【ID[A-P]{64}】');
  static final _digits = RegExp('[０-９]');
  static String _ascii(String value) => value.replaceAllMapped(
    _digits,
    (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0xfee0),
  );

  String token(String account) {
    final digest = _mac
        .convert(utf8.encode(account.trim().toUpperCase()))
        .bytes;
    final chars = String.fromCharCodes([
      for (final byte in digest) ...[65 + (byte >> 4), 65 + (byte & 15)],
    ]);
    return '【ID$chars】';
  }

  String protect(String text) =>
      _ascii(text).replaceAllMapped(_id, (m) => token(m[0]!));
  static String display(String value) =>
      _ascii(value)
          .replaceAll(_id, '[学号已隐去]')
          .replaceAll(_token, '[学号已隐去]')
          .replaceAll(RegExp(r'\[学号已隐去\](?:[、,，\s]*\[学号已隐去\])+'), '[学号名单已隐去]');

  /// 测试和未持久化的输入也可以直接比对，不把号码拼到解释中。
  static String forMatching(String input, String account, String? ownToken) {
    final text = _ascii(input);
    return text
        .replaceAllMapped(
          _id,
          (m) => m[0]!.toUpperCase() == account.trim().toUpperCase()
              ? '【本人】'
              : '【他人】',
        )
        .replaceAllMapped(
          _token,
          (m) => ownToken == null
              ? '【未核】'
              : m[0] == ownToken
              ? '【本人】'
              : '【他人】',
        );
  }
}
