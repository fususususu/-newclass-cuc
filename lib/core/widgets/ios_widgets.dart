import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

abstract final class IOSWidgetBridge {
  static const _channel = MethodChannel('newclass/iosWidgets');
  static bool get isIOS =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  static Future<void> publish(String key, String data) async {
    if (!isIOS) return;
    try {
      await _channel.invokeMethod<void>('publish', {'key': key, 'data': data});
    } on MissingPluginException {
      // Older hosts may not have installed the bridge.
    } on PlatformException {
      // Optional widget storage must not interrupt a successful data refresh.
    }
  }

  static Future<IOSWidgetStatus> status() async {
    try {
      final values = await _channel.invokeMapMethod<String, dynamic>('status');
      return IOSWidgetStatus(available: values?['available'] == true);
    } on MissingPluginException {
      return const IOSWidgetStatus();
    } on PlatformException {
      return const IOSWidgetStatus();
    }
  }
}

class IOSWidgetStatus {
  const IOSWidgetStatus({this.available = false});

  final bool available;
}
