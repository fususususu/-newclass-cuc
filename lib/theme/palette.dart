import 'package:material_ui/material_ui.dart';

/// The same six roles are used by Android's WidgetPalette and the live preview.
class PaletteColors {
  const PaletteColors(
    this._paper,
    this._header,
    this._ink,
    this._muted,
    this._accent,
    this._error,
  );

  final int _paper, _header, _ink, _muted, _accent, _error;
  Color get paper => Color(_paper);
  Color get header => Color(_header);
  Color get ink => Color(_ink);
  Color get muted => Color(_muted);
  Color get accent => Color(_accent);
  Color get error => Color(_error);
}

enum AppPalette {
  // Keep the persisted names stable across application and widget upgrades.
  // dart format off
  cream('奶油橘猫', '奶油',
    PaletteColors(0xFFFFFCF3, 0xFFFFE6B4, 0xFF412C20, 0xFF745C47, 0xFF994617, 0xFFAC3028),
    PaletteColors(0xFF31291F, 0xFF503923, 0xFFFFF3DF, 0xFFD0BCA6, 0xFFFFA958, 0xFFFFA59F)),
  mint('薄荷森林', '薄荷',
    PaletteColors(0xFFF1FBF6, 0xFFC8F0DD, 0xFF143B32, 0xFF44685C, 0xFF07694F, 0xFFA92E37),
    PaletteColors(0xFF152C25, 0xFF20483B, 0xFFE1FFF1, 0xFFB0D3C4, 0xFF7FE0B5, 0xFFFFB4AA)),
  sakura('樱花校园', '樱花',
    PaletteColors(0xFFFFF6F8, 0xFFFFD9E3, 0xFF492432, 0xFF795463, 0xFF9C305C, 0xFFAA2E27),
    PaletteColors(0xFF321F28, 0xFF552D40, 0xFFFFEAF1, 0xFFE1BACC, 0xFFFFA6C6, 0xFFFFB4A7)),
  sky('晴空蓝', '晴空',
    PaletteColors(0xFFF3F9FF, 0xFFD0E8FF, 0xFF163451, 0xFF425F7B, 0xFF185D99, 0xFFA73231),
    PaletteColors(0xFF172838, 0xFF223F5B, 0xFFE1F1FF, 0xFFB5CDE3, 0xFF91CCFF, 0xFFFFB4AB)),
  lavender('香芋紫', '香芋',
    PaletteColors(0xFFFAF7FF, 0xFFE8DEFF, 0xFF35274E, 0xFF645578, 0xFF66409A, 0xFFA82C3B),
    PaletteColors(0xFF272137, 0xFF42335E, 0xFFF1EAFF, 0xFFCEC0E5, 0xFFD2AEFF, 0xFFFFB3BA)),
  mono('极简黑白', '黑白',
    PaletteColors(0xFFFFFFFF, 0xFFE6E6E6, 0xFF101010, 0xFF565656, 0xFF202020, 0xFFA52E2A),
    PaletteColors(0xFF191919, 0xFF343434, 0xFFFFFFFF, 0xFFCCCCCC, 0xFFF5F5F5, 0xFFFFB4AB));
  // dart format on

  static const standard = AppPalette.sky;

  const AppPalette(this.label, this.shortLabel, this.light, this.dark);
  final String label;
  final String shortLabel;
  final PaletteColors light;
  final PaletteColors dark;

  PaletteColors colors(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;

  static AppPalette? lookup(String? key) =>
      values.where((palette) => palette.name == key).firstOrNull;
}
