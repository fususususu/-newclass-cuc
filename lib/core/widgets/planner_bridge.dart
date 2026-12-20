import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:flutter/services.dart';

import 'ios_widgets.dart';
import 'widget_bridge.dart';

const _prefix = 'com.cuc.newclass.widget.';
const _tasks = 'TasksWidgetProvider';
const _countdown = 'CountdownWidgetProvider';

Future<bool> pinPlanner({required bool tasks}) {
  final provider = tasks ? _tasks : _countdown;
  return requestWidgetPin(
    provider: provider,
    qualifiedProvider: '$_prefix$provider',
  );
}

Future<void> publishTasks(List<Map<String, dynamic>> items) =>
    _publish('planner_tasks', _tasks, items);

Future<void> publishCountdowns(List<Map<String, dynamic>> items) =>
    _publish('planner_countdowns', _countdown, items);

Future<void> _publish(
  String key,
  String provider,
  List<Map<String, dynamic>> items,
) async {
  if (kIsWeb || (!Platform.isAndroid && !IOSWidgetBridge.isIOS)) return;
  try {
    await publishWidgetData(
      key: key,
      data: jsonEncode(items),
      provider: provider,
      qualifiedProvider: '$_prefix$provider',
    );
  } on PlatformException {
    // A launcher may reject refresh even after the projection was saved.
  } on MissingPluginException {
    return;
  }
}
