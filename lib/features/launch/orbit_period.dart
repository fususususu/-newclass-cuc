import 'package:material_ui/material_ui.dart' show Color;

/// 按设备本地时间选择，预览只在当前路由生效。
enum OrbitPeriod {
  predawn('凌晨', 'predawn', 0, 5, 0xff94f5e5, 0xffc9aaff, 0xff09102c),
  sunrise('早上', 'sunrise', 5, 9, 0xffffd3a0, 0xffff967f, 0xff111c36),
  morning('上午', 'morning', 9, 11, 0xffa5f6ff, 0xffebffff, 0xff123963),
  noon('中午', 'noon', 11, 14, 0xffdefdff, 0xff71eaff, 0xff104271),
  afternoon('下午', 'afternoon', 14, 17, 0xffffe4aa, 0xff7af0ff, 0xff18466b),
  dusk('傍晚', 'dusk', 17, 19, 0xffffb98e, 0xffff83bb, 0xff190e3d),
  night('晚上', 'night', 19, 24, 0xff77efff, 0xff4f9fff, 0xff03162b);

  const OrbitPeriod(
    this.label,
    this.key,
    this.startHour,
    this.endHour,
    this._primary,
    this._secondary,
    this._sky,
  );
  final String label, key;
  final int startHour, endHour, _primary, _secondary, _sky;
  Color get primary => Color(_primary);
  Color get secondary => Color(_secondary);
  Color get sky => Color(_sky);
  String get image => 'assets/orbit/$key.webp';
  String get greeting => '$label好';
  // 首页只有日、夜两张插画，保留原来的 18 时换夜景。
  static bool useNightScene(DateTime time) =>
      time.hour < sunrise.startHour || time.hour >= 18;
  String get range =>
      '${startHour.toString().padLeft(2, '0')}:00–${endHour.toString().padLeft(2, '0')}:00';

  static OrbitPeriod at(DateTime now) =>
      values.firstWhere((p) => now.hour < p.endHour);
}
