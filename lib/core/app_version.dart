import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class AppVersion {
  const AppVersion._();

  static const _channel = MethodChannel('newclass/native');

  static bool get isIOS =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  static Future<InstalledVersion> iosBundle() async {
    final bundle = await _channel.invokeMapMethod<String, dynamic>(
      'appVersion',
    );
    final name = bundle?['name'];
    final code = bundle?['code'];
    final extended = bundle?['extended'];
    if (name is! String ||
        name.trim().isEmpty ||
        code is! int ||
        code <= 0 ||
        extended is! bool) {
      throw const FormatException('无法读取 iOS 应用版本');
    }
    return InstalledVersion(code, name.trim(), extended: extended);
  }

  static Future<String> label() async {
    try {
      if (isIOS) {
        final version = await iosBundle();
        final edition = version.extended ? '增强版' : '标准版';
        return 'newclass ${version.name} (${version.code}) · $edition';
      }
      if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
        return 'newclass';
      }
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'appVersion',
      );
      final name = '${result?['name'] ?? ''}'.trim();
      if (name.isEmpty) return 'newclass';
      final code = result?['code'];
      if (code is num) {
        return 'newclass $name (${code.toInt()})';
      }
      return 'newclass $name';
    } catch (_) {
      return 'newclass';
    }
  }
}

class InstalledVersion {
  const InstalledVersion(this.code, this.name, {this.extended = false});

  final int code;
  final String name;
  final bool extended;
}
