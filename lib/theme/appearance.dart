import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/widgets/widget_data.dart';
import 'background_settings.dart';
import 'palette.dart';

const _appPaletteKey = 'app_palette';
final ValueNotifier<String> appPalette = ValueNotifier(
  AppPalette.standard.name,
);

/// 同步应用已存主题色（启动时 prefs 已在手，避免首帧前多等一轮异步）。
void applyStoredPalette(SharedPreferences prefs) {
  String? key;
  try {
    key = prefs.getString(_appPaletteKey);
  } catch (_) {
    // Invalid preferences must not prevent startup.
  }
  appPalette.value = (AppPalette.lookup(key) ?? AppPalette.standard).name;
}

Future<void> loadAppearance({bool syncWidgets = true}) async {
  applyStoredPalette(await SharedPreferences.getInstance());
  await Future.wait([
    if (syncWidgets) syncWidgetPalette(),
    loadAppBackground(),
  ]);
}

Future<void> syncWidgetPalette() => _syncWidgets(appPalette.value);

Future<void> refreshAppearanceWidgets() => Future.wait([
  for (final provider in [
    WidgetPublisher.scheduleProvider,
    'CombinedWidgetProvider',
  ])
    HomeWidget.updateWidget(
      androidName: provider,
      qualifiedAndroidName:
          '${WidgetPublisher.androidPackage}.widget.$provider',
    ),
]);

Future<void> _syncWidgets(String key) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  try {
    final current = await HomeWidget.getWidgetData<String>(_appPaletteKey);
    if (current == key || (current == null && key == AppPalette.cream.name)) {
      return;
    }
    if (await HomeWidget.saveWidgetData(_appPaletteKey, key) == true) {
      await refreshAppearanceWidgets();
    }
  } catch (_) {
    // The app preference is authoritative. Retry on the next startup if the
    // optional Android widget store was unavailable.
  }
}

class AppearancePreferences extends StatefulWidget {
  const AppearancePreferences({super.key});

  @override
  State<AppearancePreferences> createState() => _AppearancePreferencesState();
}

class _AppearancePreferencesState extends State<AppearancePreferences> {
  bool _saving = false;

  Future<void> _select(AppPalette palette) async {
    if (_saving || appPalette.value == palette.name) return;
    _saving = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString(_appPaletteKey, palette.name)) {
        throw StateError('无法保存应用主题');
      }
      appPalette.value = palette.name;
      await _syncWidgets(palette.name);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('应用主题未能保存，请重试')));
      }
    } finally {
      _saving = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: scheme.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('应用主题', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              '浅色和深色模式跟随系统',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            ValueListenableBuilder<String>(
              valueListenable: appPalette,
              builder: (context, selected, _) => Wrap(
                spacing: 8,
                children: [
                  for (final palette in AppPalette.values)
                    ChoiceChip(
                      label: Text(palette.label),
                      selected: selected == palette.name,
                      avatar: CircleAvatar(
                        backgroundColor: palette
                            .colors(theme.brightness)
                            .accent,
                      ),
                      onSelected: (_) => _select(palette),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
