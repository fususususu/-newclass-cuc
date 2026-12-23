import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'appearance.dart';
import 'background_settings.dart';

/// Scope transparency to the main shell. Dialogs and editor routes keep their
/// opaque MaterialApp theme even when a custom image is active.
class AppBackground extends StatelessWidget {
  const AppBackground({super.key, required this.child});
  final Widget child;

  @override
  Widget build(
    BuildContext context,
  ) => ValueListenableBuilder<BackgroundSettings>(
    valueListenable: appBackground,
    child: child,
    builder: (context, settings, child) {
      final base = Theme.of(context);
      final photo = settings.active ? settings.photo : null;
      if (photo == null) {
        // 无背景图时不走 LayoutBuilder、不套新 Theme：此前每次
        // shell 重建（切 tab）都重新布局整棵子树。
        return Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(child: _PageSky(colors: base.colorScheme)),
            child!,
          ],
        );
      }
      return LayoutBuilder(
        builder: (context, constraints) {
          final contrast = photo.contrast(settings.style, constraints.biggest);
          // Keep the subtree in the same slot when the user turns the photo off.
          return Stack(
            fit: StackFit.expand,
            children: [
              RepaintBoundary(
                child: CustomPaint(
                  painter: PhotoPainter(photo, settings.style, contrast.veil),
                ),
              ),
              Theme(
                data: backgroundTheme(
                  base,
                  contrast.mode,
                  settings.style.opacity,
                ),
                child: child!,
              ),
            ],
          );
        },
      );
    },
  );
}

class _PageSky extends StatelessWidget {
  const _PageSky({required this.colors});
  final ColorScheme colors;

  @override
  Widget build(BuildContext context) {
    final top = colors.primary == const Color(0xFF3463DB)
        ? const Color(0xFFDFEBFF)
        : Color.lerp(colors.surface, colors.primaryContainer, .63)!;
    return ColoredBox(
      color: colors.surface,
      child: Align(
        alignment: Alignment.topCenter,
        child: Container(
          height: 297,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [top, colors.surface],
            ),
          ),
        ),
      ),
    );
  }
}

// backgroundTheme 结果缓存：此前每次 build 都新建 ThemeData，
// Theme InheritedWidget 判定变化后整棵页面子树跟着 rebuild，
// 有背景图时切 tab/滚动都付全页重建成本。输入未变返回同一实例。
ThemeData? _bgThemeBase;
Brightness? _bgThemeMode;
double? _bgThemeOpacity;
ThemeData? _bgThemeCache;

ThemeData backgroundTheme(ThemeData base, Brightness mode, double opacity) {
  if (identical(_bgThemeBase, base) &&
      _bgThemeMode == mode &&
      _bgThemeOpacity == opacity &&
      _bgThemeCache != null) {
    return _bgThemeCache!;
  }
  final result = _backgroundTheme(base, mode, opacity);
  _bgThemeBase = base;
  _bgThemeMode = mode;
  _bgThemeOpacity = opacity;
  return _bgThemeCache = result;
}

ThemeData _backgroundTheme(ThemeData base, Brightness mode, double opacity) {
  final dark = mode == Brightness.dark;
  final theme = base.brightness == mode
      ? base
      : dark
      ? AppTheme.dark(appPalette.value)
      : AppTheme.light(appPalette.value);
  final colors = theme.colorScheme;
  final ink = dark ? Colors.white : Colors.black;
  Color panel(Color color) => color.withValues(alpha: opacity);
  final card = panel(colors.surfaceContainerLowest);
  return theme.copyWith(
    scaffoldBackgroundColor: Colors.transparent,
    cardTheme: theme.cardTheme.copyWith(color: card),
    navigationRailTheme: theme.navigationRailTheme.copyWith(
      backgroundColor: panel(colors.surfaceContainerLow),
    ),
    textTheme: theme.textTheme.apply(bodyColor: ink, displayColor: ink),
    colorScheme: colors.copyWith(
      surface: Colors.transparent,
      onSurface: ink,
      onSurfaceVariant: Color.lerp(ink, colors.onSurfaceVariant, .22),
      surfaceContainerLowest: card,
      surfaceContainerLow: panel(colors.surfaceContainerLow),
      surfaceContainer: panel(colors.surfaceContainer),
      surfaceContainerHigh: panel(colors.surfaceContainerHigh),
      surfaceContainerHighest: panel(colors.surfaceContainerHighest),
    ),
  );
}

/// Same crop, filter radius (relative to the short edge), and brightness in the
/// live shell, crop editor, wallpaper preview, and exported PNG.
class PhotoPainter extends CustomPainter {
  const PhotoPainter(this.photo, this.style, [this.veil = Colors.transparent]);
  final BackgroundPhoto photo;
  final BackgroundStyle style;
  final Color veil;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    final paint = Paint()..filterQuality = FilterQuality.medium;
    if (style.blur > 0) {
      final sigma = style.blur * size.shortestSide / 360;
      paint.imageFilter = ui.ImageFilter.blur(
        sigmaX: sigma,
        sigmaY: sigma,
        tileMode: TileMode.clamp,
      );
    }
    canvas.save();
    canvas.clipRect(bounds);
    canvas.drawImageRect(
      photo.image,
      style.crop(photo.size, size),
      bounds,
      paint,
    );
    if (style.brightness != 0) {
      final tint = style.brightness > 0 ? Colors.white : Colors.black;
      canvas.drawRect(
        bounds,
        Paint()..color = tint.withValues(alpha: style.brightness.abs()),
      );
    }
    if (veil.a > 0) canvas.drawRect(bounds, Paint()..color = veil);
    canvas.restore();
  }

  @override
  bool shouldRepaint(PhotoPainter old) =>
      photo != old.photo || style != old.style || veil != old.veil;
}
