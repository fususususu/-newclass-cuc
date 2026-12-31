import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class AppVersion {
  const AppVersion._();

  /// 可见版本号规矩（用户 2026-12-24 定）：第 N 版 = 1.0.N，
  /// pubspec version 同步为 1.0.N+N，每次推送打包前 +1。
  /// 本常量与 pubspec 必须一致，设置/关于页读原生版本显示，
  /// 同步失败诊断尾部带 [diagTag]，截图一眼辨版本。
  static const buildNumber = 69;
  static const displayName = '1.0.69';
  static const diagTag = 'v1.0.69';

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
        return '协和 ${version.name} (${version.code}) · $edition';
      }
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
        return '协和 $displayName ($buildNumber)';
      }
      if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
        return '协和';
      }
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'appVersion',
      );
      final name = '${result?['name'] ?? ''}'.trim();
      if (name.isEmpty) return '协和';
      final code = result?['code'];
      if (code is num) {
        return '协和 $name (${code.toInt()})';
      }
      return '协和 $name';
    } catch (_) {
      return '协和';
    }
  }
}

class InstalledVersion {
  const InstalledVersion(this.code, this.name, {this.extended = false});

  final int code;
  final String name;
  final bool extended;
}
