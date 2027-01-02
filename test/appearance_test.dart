import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/features/settings/settings_screen.dart';
import 'package:newclass/features/settings/widget_preferences.dart';
import 'package:newclass/theme/app_theme.dart';
import 'package:newclass/theme/appearance.dart';
import 'package:newclass/theme/palette.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

void main() {
  test('all six palettes have distinct, legible day and night schemes', () {
    expect(AppPalette.values, hasLength(6));
    expect(AppTheme.light().colorScheme, AppTheme.light('invalid').colorScheme);
    expect(AppTheme.dark().colorScheme, AppTheme.dark('invalid').colorScheme);
    for (final brightness in Brightness.values) {
      final accents = <Color>{};
      final surfaces = <Color>{};
      for (final palette in AppPalette.values) {
        final theme = brightness == Brightness.light
            ? AppTheme.light(palette.name)
            : AppTheme.dark(palette.name);
        final c = theme.colorScheme;
        final preview = palette.colors(brightness);
        expect(c.brightness, brightness);
        expect(theme.scaffoldBackgroundColor, c.surface);
        accents.add(c.primary);
        surfaces.add(c.surface);
        for (final (text, background) in [
          (c.onSurface, c.surface),
          (c.onSurfaceVariant, c.surfaceContainerLowest),
          (c.onPrimary, c.primary),
          (c.onPrimaryContainer, c.primaryContainer),
          (c.onSecondaryContainer, c.secondaryContainer),
          (c.onTertiaryContainer, c.tertiaryContainer),
          (preview.ink, preview.paper),
          (preview.muted, preview.header),
          (preview.accent, preview.header),
          (preview.error, preview.paper),
        ]) {
          final a = text.computeLuminance();
          final b = background.computeLuminance();
          expect(
            (math.max(a, b) + .05) / (math.min(a, b) + .05),
            greaterThanOrEqualTo(4.5),
            reason: '${palette.name} $brightness $text on $background',
          );
        }
      }
      expect(accents, hasLength(6));
      expect(surfaces, hasLength(6));
    }
  });

  final saved = <String, Object?>{};
  final refreshed = <String>[];
  const channel = MethodChannel('home_widget');
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    appPalette.value = 'cream';
    saved.clear();
    refreshed.clear();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map;
      if (call.method == 'getWidgetData') return saved[args['id']];
      if (call.method == 'saveWidgetData') {
        saved[args['id'] as String] = args['data'];
      }
      if (call.method == 'updateWidget') {
        refreshed.add(args['android'] as String);
      }
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  });

  testWidgets('fresh installs use sky and explicit cream selections survive', (
    tester,
  ) async {
    await loadAppearance(syncWidgets: false);
    expect(appPalette.value, 'sky');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('app_palette'), isFalse);
    await prefs.setString('app_palette', 'cream');
    await loadAppearance(syncWidgets: false);
    expect(appPalette.value, 'cream');
  });

  testWidgets(
    'application palette persists without replacing a pinned widget color',
    (tester) async {
      saved['widget_palette'] = 'mint';
      SharedPreferences.setMockInitialValues({'app_palette': 'unknown'});
      await loadAppearance();
      expect(appPalette.value, 'sky');
      expect(saved['app_palette'], 'sky');
      expect(
        refreshed,
        unorderedEquals([
          'TodayScheduleWidgetProvider',
          'CombinedWidgetProvider',
        ]),
      );
      refreshed.clear();
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: AppearancePreferences())),
      );
      for (final p in AppPalette.values) {
        expect(find.text(p.label), findsOneWidget);
      }
      await tester.tap(find.text('香芋紫'));
      await tester.pumpAndSettle();
      expect(appPalette.value, 'lavender');
      expect(saved, {'app_palette': 'lavender', 'widget_palette': 'mint'});
      expect(
        refreshed,
        unorderedEquals([
          'TodayScheduleWidgetProvider',
          'CombinedWidgetProvider',
        ]),
      );
      appPalette.value = 'sky';
      await loadAppearance();
      expect(appPalette.value, 'lavender');
      expect(
        refreshed,
        unorderedEquals([
          'TodayScheduleWidgetProvider',
          'CombinedWidgetProvider',
        ]),
      );
    },
  );

  testWidgets(
    'previews share app, independent and legacy choices and opacity',
    (tester) async {
      late WidgetPreviewColors preview;
      Future<void> show() async {
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    WidgetPreviewBuilder(
                      builder: (context, colors) {
                        preview = colors;
                        return const SizedBox();
                      },
                    ),
                    const WidgetPreferences(),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      Future<void> tap(String label) async {
        final chip = find.widgetWithText(ChoiceChip, label);
        await tester.ensureVisible(chip);
        await tester.pumpAndSettle();
        await tester.tap(chip);
        await tester.pumpAndSettle();
      }

      saved['widget_opacity'] = 50;
      appPalette.value = 'sky';
      await show();
      expect(preview.paper, AppPalette.sky.light.paper.withAlpha(127));
      expect(preview.ink, AppPalette.sky.light.ink);
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await tester.pumpAndSettle();
      expect(preview.ink, AppPalette.sky.dark.ink);
      await tap('樱花');
      expect(preview.ink, AppPalette.sakura.light.ink);
      await tap('深色');
      expect(saved['widget_palette'], 'dark:sakura');
      appPalette.value = 'mono';
      await show();
      expect(preview.ink, AppPalette.sakura.dark.ink);
      await tap('跟随系统');
      expect(saved['widget_palette'], 'auto:sakura');
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      await tester.pumpAndSettle();
      expect(preview.ink, AppPalette.sakura.light.ink);
      await tap('跟随应用');
      expect(preview.ink, AppPalette.mono.light.ink);
      expect(saved['widget_palette'], 'system');
      saved['widget_palette'] = 'dark';
      await show();
      expect(preview.ink, AppPalette.cream.dark.ink);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'dark settings and preview controls fit a narrow screen with large text',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 700);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      saved['widget_palette'] = 'auto:sky';
      final store = SettingsStore(
        await SharedPreferences.getInstance(),
        FakeCredentialStore(),
      );
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: store,
          child: MaterialApp(
            darkTheme: AppTheme.dark('mono'),
            home: Scaffold(
              body: Builder(
                builder: (context) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: const TextScaler.linear(1.4)),
                  child: const SettingsScreen(),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final label in ['应用主题', '桌面组件', '校园综合 · 4×2', '跟随系统']) {
        await tester.scrollUntilVisible(
          find.text(label),
          210,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    },
  );
}
