import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

const backgroundChannel = MethodChannel('newclass/background');

Completer<void>? _tail;

/// Serialize only short read-modify-write operations. Never hold this over HTTP.
Future<T> withCacheLock<T>(Future<T> Function() write) async {
  final previous = _tail;
  final current = _tail = Completer<void>();
  if (previous != null) await previous.future;
  try {
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) {
      return await write();
    }
    try {
      await backgroundChannel.invokeMethod<bool>('acquire');
    } on MissingPluginException {
      if (!Platform.isIOS) rethrow;
      return await write();
    }
    try {
      return await write();
    } finally {
      await backgroundChannel.invokeMethod<void>('release');
    }
  } finally {
    if (_tail == current) _tail = null;
    current.complete();
  }
}
