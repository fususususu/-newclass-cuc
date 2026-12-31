import 'package:material_ui/material_ui.dart';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;

import 'palette.dart';

abstract final class AppTheme {
  static ThemeData light([String? palette]) =>
      _build(Brightness.light, palette);
  static ThemeData dark([String? palette]) => _build(Brightness.dark, palette);

  static ColorScheme _scheme(Brightness brightness, AppPalette palette) {
    final dark = brightness == Brightness.dark;
    if (palette == AppPalette.sky) {
      Color tone(int day, int night) => Color(dark ? night : day);
      return ColorScheme.fromSeed(
        seedColor: const Color(0xFF3463DB),
        brightness: brightness,
      ).copyWith(
        primary: tone(0xFF3463DB, 0xFFAFC7FF),
        onPrimary: tone(0xFFFFFFFF, 0xFF0F3063),
        primaryContainer: tone(0xFFE6EFFF, 0xFF263F6A),
        onPrimaryContainer: tone(0xFF2657C5, 0xFFDBE6FF),
        surface: tone(0xFFF5F7FC, 0xFF101620),
        onSurface: tone(0xFF172541, 0xFFE4EDFF),
        onSurfaceVariant: tone(0xFF596B86, 0xFFB2C2DD),
        surfaceContainerLowest: tone(0xFFFFFFFF, 0xFF1B2535),
        surfaceContainerLow: tone(0xFFF0F5FF, 0xFF1F2B3E),
        surfaceContainer: tone(0xFFEBF1FB, 0xFF233249),
        surfaceContainerHigh: tone(0xFFE4EDFC, 0xFF2B3A54),
        surfaceContainerHighest: tone(0xFFDCE8F9, 0xFF374865),
        surfaceTint: tone(0xFF3463DB, 0xFFAFC7FF),
        outline: tone(0xFF798AA5, 0xFF8C9DB8),
        outlineVariant: tone(0xFFDFE7F3, 0xFF344258),
        shadow: tone(0xFF234880, 0xFF000000),
      );
    }
    if (palette != AppPalette.cream) {
      final tone = palette.colors(brightness);
      Color surface(double amount) =>
          Color.lerp(tone.paper, tone.accent, amount)!;
      return ColorScheme.fromSeed(
        seedColor: palette.light.accent,
        brightness: brightness,
        dynamicSchemeVariant: palette == AppPalette.mono
            ? DynamicSchemeVariant.monochrome
            : DynamicSchemeVariant.tonalSpot,
      ).copyWith(
        surface: dark
            ? Color.lerp(tone.paper, Colors.black, .28)
            : surface(.04),
        onSurface: tone.ink,
        onSurfaceVariant: tone.muted,
        surfaceContainerLowest: tone.paper,
        surfaceContainerLow: surface(.055),
        surfaceContainer: surface(.085),
        surfaceContainerHigh: surface(.12),
        surfaceContainerHighest: surface(.16),
        primary: tone.accent,
        surfaceTint: tone.accent,
        primaryContainer: tone.header,
        onPrimaryContainer: tone.ink,
        outlineVariant: surface(.24),
      );
    }
    Color pair(int day, int night) => Color(dark ? night : day);
    return ColorScheme.fromSeed(
      seedColor: const Color(0xFF765512),
      brightness: brightness,
    ).copyWith(
      surface: pair(0xFFFFF7EB, 0xFF211B14),
      onSurface: pair(0xFF382A1C, 0xFFF7EDE0),
      onSurfaceVariant: pair(0xFF675744, 0xFFCBBBA7),
      surfaceContainerLowest: pair(0xFFFFFDF6, 0xFF2A2219),
      surfaceContainerLow: pair(0xFFFFF3DD, 0xFF30271D),
      surfaceContainer: pair(0xFFF6ECDD, 0xFF352B20),
      surfaceContainerHigh: pair(0xFFF0E4D1, 0xFF403327),
      surfaceContainerHighest: pair(0xFFEADDC8, 0xFF493B2B),
      primary: pair(0xFF765512, 0xFFF2CE82),
      onPrimary: pair(0xFFFFF9EB, 0xFF3D2907),
      primaryContainer: pair(0xFFEBD7A5, 0xFF55401D),
      onPrimaryContainer: pair(0xFF412C08, 0xFFFFE6AD),
      secondary: pair(0xFF116B56, 0xFF88D8BB),
      onSecondary: pair(0xFFFFFFFF, 0xFF07392D),
      secondaryContainer: pair(0xFFDDF3E9, 0xFF183E38),
      onSecondaryContainer: pair(0xFF125740, 0xFFB8F1DC),
      tertiary: pair(0xFF923854, 0xFFF5A8BF),
      onTertiary: pair(0xFFFFF9FA, 0xFF4D142B),
      tertiaryContainer: pair(0xFFF8DEE2, 0xFF502E38),
      onTertiaryContainer: pair(0xFF782D47, 0xFFFFD3DE),
      outlineVariant: pair(0xFFE9DCC6, 0xFF514131),
      outline: pair(0xFF87735B, 0xFFB39E88),
    );
  }

  static ThemeData _build(Brightness brightness, String? palette) {
    final colors = _scheme(
      brightness,
      AppPalette.lookup(palette) ?? AppPalette.standard,
    );
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: colors,
      fontFamily: defaultTargetPlatform == TargetPlatform.windows
          ? 'Microsoft YaHei UI'
          : null,
    );
    final text = base.textTheme.apply(
      bodyColor: colors.onSurface,
      displayColor: colors.onSurface,
    );
    final type = text.copyWith(
      headlineSmall: text.headlineSmall?.copyWith(
        fontSize: 29,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.8,
      ),
      titleLarge: text.titleLarge?.copyWith(
        fontSize: 20,
        fontWeight: FontWeight.w700,
      ),
      titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w700),
      titleSmall: text.titleSmall?.copyWith(fontWeight: FontWeight.w700),
      labelLarge: text.labelLarge?.copyWith(
        fontSize: 15,
        fontWeight: FontWeight.w700,
      ),
    );
    OutlineInputBorder field(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(20),
          borderSide: BorderSide(color: color, width: width),
        );
    final rounded = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(24),
    );
    return base.copyWith(
      // 页面转场完全去掉：140ms 纯淡入本身就是新旧页面交叉淡化，
      // 录屏逐帧看即重影。用户要丝滑=即时，切换/返回 0ms 落定。
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: _InstantTransitionsBuilder(),
          TargetPlatform.iOS: _InstantTransitionsBuilder(),
          TargetPlatform.macOS: _InstantTransitionsBuilder(),
          TargetPlatform.windows: _InstantTransitionsBuilder(),
          TargetPlatform.linux: _InstantTransitionsBuilder(),
          TargetPlatform.fuchsia: _InstantTransitionsBuilder(),
        },
      ),
      // 无水波纹：InkRipple 每次点按启动 300ms 动画逐帧重绘
      // 整卡，快速连点/切页时与首帧抢栅格。点按反馈靠高亮色，
      // 界面即时落定优先。
      splashFactory: NoSplash.splashFactory,
      textTheme: type,
      scaffoldBackgroundColor: colors.surface,
      cardTheme: CardThemeData(
        margin: EdgeInsets.zero,
        color: colors.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        // 卡片去阴影改描边：全 App 数十张卡 elevation 阴影在
        // 滚动时逐张离屏模糊合成，低端机掉帧主因之一。
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: colors.outlineVariant),
        ),
        shadowColor: Colors.transparent,
        elevation: 0,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: colors.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
      appBarTheme: AppBarTheme(
        titleTextStyle: type.titleLarge,
        surfaceTintColor: Colors.transparent,
        backgroundColor: colors.surface,
        foregroundColor: colors.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.surfaceContainerLowest,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 16,
        ),
        labelStyle: type.bodyLarge?.copyWith(color: colors.onSurfaceVariant),
        hintStyle: type.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
        prefixIconColor: colors.onSurfaceVariant,
        enabledBorder: field(colors.outlineVariant),
        border: field(colors.outlineVariant),
        focusedBorder: field(colors.primary, 1.5),
        errorBorder: field(colors.error),
        focusedErrorBorder: field(colors.error, 1.5),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 50),
          shape: rounded,
          textStyle: type.labelLarge,
          disabledBackgroundColor: colors.surfaceContainerHighest,
          disabledForegroundColor: colors.onSurfaceVariant,
        ),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: colors.surfaceContainerLow,
        indicatorColor: colors.primaryContainer,
        selectedIconTheme: IconThemeData(color: colors.onPrimaryContainer),
        unselectedIconTheme: IconThemeData(color: colors.onSurfaceVariant),
        selectedLabelTextStyle: type.labelLarge?.copyWith(
          color: colors.primary,
        ),
        unselectedLabelTextStyle: type.labelMedium?.copyWith(
          color: colors.onSurfaceVariant,
        ),
      ),
      dividerTheme: DividerThemeData(
        color: colors.outlineVariant,
        thickness: 1,
        space: 1,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        modalBackgroundColor: colors.surfaceContainerLowest,
        backgroundColor: colors.surface,
        constraints: const BoxConstraints(maxWidth: 560),
        showDragHandle: true,
        dragHandleColor: colors.outlineVariant,
        elevation: 0,
        modalElevation: 0,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: colors.surfaceContainerLowest,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: colors.onSurface,
        contentTextStyle: type.bodyMedium?.copyWith(color: colors.surface),
        actionTextColor: colors.surface,
        shape: rounded,
      ),
    );
  }
}

/// 0ms 即时转场：不做任何交叉淡化/缩放/平移，新页面一帧落定，
/// 消除切换与返回时的新旧页面叠加重影。
class _InstantTransitionsBuilder extends PageTransitionsBuilder {
  const _InstantTransitionsBuilder();

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Duration get reverseTransitionDuration => Duration.zero;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;
}
