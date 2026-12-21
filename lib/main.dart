import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'core/storage/settings_store.dart';
import 'core/widgets/widget_data.dart';
import 'core/usage_tracker.dart';
import 'data/schedule_service.dart';
import 'features/schedule/home_layout.dart';
import 'theme/appearance.dart';
import 'theme/background_settings.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  homeLayout.value = HomeLayout.load(prefs);
  final widgets = WidgetPublisher();
  final store = SettingsStore(prefs, SecureCredentialStore(), widgets: widgets);
  applyStoredPalette(prefs);
  await store.load();
  final scheduleService = ScheduleService(store: store, widgets: widgets);

  // 自定义背景图（最高 6MP 解码）不挡首帧：先出界面，解码完再淡入背景。
  unawaited(loadAppBackground());
  runApp(
    NewClassApp(
      store: store,
      usage: UsageTracker(prefs),
      scheduleService: scheduleService,
      widgets: widgets,
    ),
  );
}
