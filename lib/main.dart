import 'dart:async';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'features/cloud/cloud_sync.dart';
import 'core/storage/settings_store.dart';
import 'core/widgets/widget_data.dart';
import 'core/usage_tracker.dart';
import 'data/schedule_service.dart';
import 'features/schedule/home_layout.dart';
import 'features/launch/orbit_opening.dart';
import 'features/launch/orbit_period.dart';
import 'theme/appearance.dart';
import 'theme/background_settings.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final direct = skipDirectLaunch();
  final prefs = await SharedPreferences.getInstance();
  homeLayout.value = HomeLayout.load(prefs);
  final widgets = WidgetPublisher();
  final store = SettingsStore(prefs, SecureCredentialStore(), widgets: widgets);
  applyStoredPalette(prefs);
  Future<Widget> loadApp() async {
    await store.load();
    if (defaultTargetPlatform == TargetPlatform.android) {
      CloudSync.instance.attach(store);
    }
    final scheduleService = ScheduleService(store: store, widgets: widgets);
    // 自定义背景图的解码不阻塞首帧。
    unawaited(loadAppBackground());
    return NewClassApp(
      store: store,
      usage: UsageTracker(prefs),
      scheduleService: scheduleService,
      widgets: widgets,
    );
  }

  final app = loadApp();
  final a11y = WidgetsBinding.instance.platformDispatcher.accessibilityFeatures;
  if (!(prefs.getBool(orbitPreference) ?? true) ||
      a11y.disableAnimations ||
      a11y.accessibleNavigation ||
      await direct) {
    runApp(await app);
  } else {
    runApp(OrbitBootstrap(app: app, period: OrbitPeriod.at(DateTime.now())));
  }
}
