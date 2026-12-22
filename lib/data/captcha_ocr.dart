import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class CaptchaOcr {
  const CaptchaOcr._();

  static const _channel = MethodChannel('newclass/native');

  // This flag also enables unattended submissions. iOS uses display-only
  // assistance inside the manual sheet and must never enter this path.
  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static bool get supportsPreview =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// OCR 平台通道硬超时：原生模型卡死时不能无限等，
  /// 超时按识别失败处理，转手动输入或下一轮。
  static const solveTimeout = Duration(seconds: 10);

  static Future<bool> showPreview(Uint8List imageBytes) async {
    if (!supportsPreview || imageBytes.isEmpty) return false;
    try {
      return await _channel
              .invokeMethod<bool>('showCaptchaPreview', {'bytes': imageBytes})
              .timeout(const Duration(seconds: 5)) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    } on TimeoutException {
      return false;
    }
  }

  static Future<String?> solve(
    Uint8List imageBytes, {
    Duration timeout = solveTimeout,
  }) async {
    if (!isSupported) return null;
    try {
      final texts = await _channel
          .invokeListMethod<String>('ocrCaptcha', {'bytes': imageBytes})
          .timeout(timeout);
      if (texts == null) return null;
      for (final text in texts) {
        // 协和验证码是 4 位字母数字：先按代码提取。先算算术会把
        // 含 x/数字的代码（如 2x34）误算成算式答案，验证码必错。
        final code = solveCode(text);
        if (code != null) return code;
        final answer = solveText(text);
        if (answer != null) return '$answer';
      }
    } catch (_) {}
    return null;
  }

  /// 协和老正方验证码为 4 位字母数字混合，直接提取。
  @visibleForTesting
  static String? solveCode(String input) {
    final cleaned = input.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
    return RegExp(r'^[A-Za-z0-9]{4}$').hasMatch(cleaned) ? cleaned : null;
  }

  @visibleForTesting
  static int? solveText(String input) {
    final text = input
        .replaceAll('O', '0')
        .replaceAll('o', '0')
        .replaceAll('×', '*')
        .replaceAll('x', '*')
        .replaceAll('X', '*')
        .replaceAll('÷', '/')
        .replaceAll('−', '-')
        .replaceAll('—', '-')
        .replaceAll('–', '-')
        .replaceAll('＋', '+')
        .replaceAll('十', '+');
    final match = RegExp(r'(\d+)\s*([+\-*/])\s*(\d+)').firstMatch(text);
    if (match == null) return null;
    final a = int.tryParse(match.group(1)!);
    final b = int.tryParse(match.group(3)!);
    if (a == null || b == null) return null;
    switch (match.group(2)) {
      case '+':
        return a + b;
      case '-':
        return a - b;
      case '*':
        return a * b;
      case '/':
        return b == 0 ? null : a ~/ b;
    }
    return null;
  }
}
