import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:home_widget/home_widget.dart';

import 'widget_bridge.dart';
import 'widget_data.dart';

enum CampusWidget {
  nextClass('下一节课', 'NextClassWidgetProvider', '2×1 · 跨日查找下次上课时间和教室'),
  week('完整周课表', 'WeekScheduleWidgetProvider', '4×4 · 周一到周日，可上下滚动'),
  weather('校园天气', 'CampusWeatherWidgetProvider', '2×2 · 从今日页同步气温和降水概率'),
  cat('校园橘猫', 'CampusCatWidgetProvider', '2×2 · 跟随课表和作息，点按打开猫咪小屋'),
  schedule('今日课表', WidgetPublisher.scheduleProvider, '2×2 · 课程进度与上下课倒计时'),
  power('寝室电费', WidgetPublisher.electricityProvider, '2×2 · 余额与近期读数变化'),
  combined('校园综合', 'CombinedWidgetProvider', '4×2 · 拉高后还能查看天气和待办'),
  tasks('作业与待办', 'TasksWidgetProvider', '3×2 · 按截止时间排序'),
  countdown('校历倒计时', 'CountdownWidgetProvider', '2×1 · 缩小看最近一项，拉高看列表');

  const CampusWidget(this.title, this.provider, this.description);
  final String title;
  final String provider;
  final String description;
  String get qualified => '${WidgetPublisher.androidPackage}.widget.$provider';
  Future<bool> pin() =>
      requestWidgetPin(provider: provider, qualifiedProvider: qualified);
}

typedef WidgetInstance = ({int id, CampusWidget kind});

Future<List<WidgetInstance>> installedCampusWidgets() async {
  final result = <WidgetInstance>[];
  for (final info in await HomeWidget.getInstalledWidgets()) {
    final id = info.androidWidgetId;
    final name = info.androidClassName?.split('.').last;
    final kind = CampusWidget.values
        .where((kind) => kind.provider == name)
        .firstOrNull;
    if (id != null && id > 0 && kind != null) result.add((id: id, kind: kind));
  }
  return result..sort((a, b) => a.id.compareTo(b.id));
}

/// An editable draft. Global palette, opacity and tomorrow stay in the original
/// HomeWidget keys so either settings entry can keep changing those values.
class WidgetOptions {
  static const globalKey = 'widget_style_v3';
  static String key(int? id) => id == null ? globalKey : '${globalKey}_$id';
  static const _native = MethodChannel('newclass/native');
  static const radii = [0, 12, 23, 32];
  String palette = 'system';
  int opacity = 100;
  bool tomorrow = true;
  int font = 100;
  int radius = 23;
  String mode = 'card';
  Uint8List? image;
  bool weather = true;
  bool tasks = true;
  bool trend = true;
  bool independent = false;

  static Map<String, dynamic>? _decode(String? raw) {
    if (raw == null) return null;
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  static Future<WidgetOptions> load(int? id) async {
    final (color, alpha, tomorrow, global) = await (
      HomeWidget.getWidgetData<String>('widget_palette'),
      HomeWidget.getWidgetData<int>('widget_opacity'),
      HomeWidget.getWidgetData<bool>('widget_show_tomorrow'),
      HomeWidget.getWidgetData<String>(globalKey),
    ).wait;
    final local = id == null
        ? null
        : _decode(await HomeWidget.getWidgetData<String>(key(id)));
    final data = local ?? _decode(global) ?? <String, dynamic>{};
    T read<T>(String name, T fallback) =>
        data[name] is T ? data[name] as T : fallback;
    final options = WidgetOptions()
      ..independent = local != null
      ..palette = local?['palette'] is String
          ? local!['palette'] as String
          : color ?? 'system'
      ..opacity =
          (local?['opacity'] is int ? local!['opacity'] as int : alpha ?? 100)
              .clamp(0, 100)
      ..tomorrow = local?['tomorrow'] is bool
          ? local!['tomorrow'] as bool
          : tomorrow ?? true
      ..font = read('font', 100).clamp(80, 130)
      ..radius = radii.contains(data['radius']) ? read('radius', 23) : 23
      ..weather = read('weather', true)
      ..tasks = read('tasks', true)
      ..trend = read('trend', true);
    final photo = read('image', '');
    if (photo.isNotEmpty && photo.length <= 131072) {
      try {
        options.image = base64Decode(photo);
      } on FormatException {
        // Restore the card if the thumbnail is corrupt.
      }
    }
    options.mode = switch (data['mode']) {
      'image' when options.image != null => 'image',
      'text' => 'text',
      _ => 'card',
    };
    return options;
  }

  Future<bool> pickImage() async {
    final bytes = await _native.invokeMethod<Uint8List>('pickWidgetImage');
    if (bytes == null) return false;
    if (bytes.isEmpty || bytes.length > 96 * 1024) {
      throw const FormatException();
    }
    image = bytes;
    mode = 'image';
    return true;
  }

  Future<void> save(WidgetInstance? instance, {bool reset = false}) async {
    final id = instance?.id;
    if (id != null && !(await installedCampusWidgets()).contains(instance)) {
      throw StateError('桌面组件已移除');
    }
    Future<void> write<T>(String name, T? value) async {
      if (await HomeWidget.saveWidgetData<T>(name, value, deleteFile: false) !=
          true) {
        throw StateError('无法保存设置');
      }
    }

    if (id == null) {
      await write('widget_palette', palette);
      await write('widget_opacity', opacity);
      await write('widget_show_tomorrow', tomorrow);
    }
    await write<String>(
      key(id),
      reset
          ? null
          : jsonEncode({
              if (id != null) ...{
                'palette': palette,
                'opacity': opacity,
                'tomorrow': tomorrow,
              },
              'font': font,
              'radius': radius,
              'mode': mode,
              if (image != null) 'image': base64Encode(image!),
              'weather': weather,
              'tasks': tasks,
              'trend': trend,
            }),
    );
    // Every CampusWidgetProvider recomputes all instances, even with no IDs.
    final provider = instance?.kind ?? CampusWidget.schedule;
    await HomeWidget.updateWidget(
      androidName: provider.provider,
      qualifiedAndroidName: provider.qualified,
    );
  }
}
