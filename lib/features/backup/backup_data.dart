import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/schedule/schedule_preferences.dart';
import '../../core/widgets/widget_options.dart';
import '../../data/update_service.dart';
import '../../theme/background_settings.dart';
import '../../theme/palette.dart';
import '../schedule/cat_profile.dart';
import '../schedule/home_layout.dart';

enum BackupItem {
  appearance('主题、首页布局与背景调节'),
  preferences('课表显示与作息'),
  widgets('桌面组件默认设置'),
  cat('猫咪昵称与开关'),
  updates('自动更新检查与下载线路');

  const BackupItem(this.label);
  final String label;

  // Preserve the complete wire schema when reading codes from another OS.
  bool get supported =>
      defaultTargetPlatform != TargetPlatform.iOS ||
      (this != widgets && this != updates);

  static Iterable<BackupItem> get available => values.where((i) => i.supported);
}

class BackupError implements Exception {
  const BackupError(this.message);
  final String message;
}

typedef _Json = Map<String, dynamic>;
const _invalid = BackupError('设置码内容不完整或格式无效');

void _check(bool valid) {
  if (!valid) throw _invalid;
}

void _fields(_Json value, Set<String> keys) {
  _check(value.length == keys.length && value.keys.every(keys.contains));
}

void _range(Object? value, int min, int max) {
  _check(value is int && value >= min && value <= max);
}

/// The platform supplies the encryption status after opening the envelope.
/// Keep the validated document immutable, including nested lists and profiles.
final class BackupData {
  BackupData._(this._document, this.items, this.account, this.password);

  final String _document;
  final Set<BackupItem> items;
  final String? account;
  final String? password;

  String encode() => _document;

  Map<String, dynamic> get settings => jsonDecode(_document)['items'] as _Json;

  factory BackupData.decode(String document, {required bool encrypted}) {
    try {
      final root = jsonDecode(document) as _Json;
      _fields(root, {'version', 'items', if (encrypted) 'credentials'});
      _check(root['version'] is int && root['version'] == 1);
      String? account, password;
      if (encrypted) {
        final credentials = root['credentials'] as _Json;
        _fields(credentials, {'account', 'password'});
        account = credentials['account'] as String;
        password = credentials['password'] as String;
        _check(account.isNotEmpty && account == account.trim());
        _check(password.trim().isNotEmpty);
      }
      final items = <BackupItem>{};
      final settings = root['items'] as _Json;
      _check(settings.isNotEmpty);
      // Older v1 codes can include retired settings. Never re-export them.
      settings.remove('reminders');
      final widgets = settings['widgets'];
      if (widgets is Map) widgets.remove('trend');
      final appearance = settings['appearance'];
      if (appearance is Map && appearance['layout'] is List) {
        (appearance['layout'] as List).removeWhere(
          (e) => e == 'power' || e == '-power',
        );
      }
      for (final entry in settings.entries) {
        final item = BackupItem.values.byName(entry.key);
        final value = entry.value as _Json;
        switch (item) {
          case BackupItem.appearance:
            _appearance(value);
          case BackupItem.preferences:
            _preferences(value);
          case BackupItem.widgets:
            _widgets(value);
          case BackupItem.cat:
            _fields(value, {'nickname', 'enabled'});
            CatProfile.fromJson({...value, 'role': 'ginger', 'rewarded': []});
            _check(!(value['nickname'] as String).contains(RegExp(r'[/\\]')));
          case BackupItem.updates:
            _fields(value, {'automatic', 'route'});
            _check(value['automatic'] is bool);
            _check(UpdateRoute.values.any((r) => r.host == value['route']));
        }
        items.add(item);
      }
      return BackupData._(
        jsonEncode(root),
        Set.unmodifiable(items),
        account,
        password,
      );
    } catch (_) {
      // Parser errors can contain the original document, including credentials.
      throw _invalid;
    }
  }
}

void _appearance(_Json value) {
  _fields(value, {'palette', 'layout', 'background'});
  _check(AppPalette.lookup(value['palette'] as String) != null);
  final layout = List<String>.from(value['layout'] as List);
  final names = HomeModule.values.asNameMap().keys.toSet();
  _check(layout.isNotEmpty);
  for (final entry in layout) {
    final name = entry.startsWith('-') ? entry.substring(1) : entry;
    // 旧备份里的外卖柜模块已下线：放行该条目，恢复时由 HomeLayout.load 忽略。
    if (name == 'pickup') continue;
    _check(names.remove(name));
  }
  final background = value['background'] as _Json;
  _fields(background, {
    'enabled',
    'x',
    'y',
    'zoom',
    'brightness',
    'blur',
    'opacity',
  });
  _check(mapEquals(background, BackgroundStyle.fromJson(background).toJson()));
}

void _preferences(_Json value) {
  _fields(value, {
    'mode',
    'profiles',
    'weekends',
    'room',
    'teacher',
    'note',
    'opacity',
  });
  for (final key in ['weekends', 'room', 'teacher', 'note']) {
    _check(value[key] is bool);
  }
  BellMode.values.byName(value['mode'] as String);
  final opacity = value['opacity'] as num;
  _check(opacity >= .2 && opacity <= 1);
  for (final profile in (value['profiles'] as _Json).entries) {
    _check(BellMode.values.byName(profile.key) != BellMode.school);
    final times = Map<String, String>.from(profile.value as Map);
    // A profile is keyed by section numbers, independent of JSON field order.
    final slots = <int, String>{};
    final seen = <int>{};
    for (final entry in times.entries) {
      var previous = 0;
      for (final part in entry.key.split(',')) {
        final section = int.parse(part);
        _check('$section' == part && section > previous && section <= 100);
        _check(seen.add(section));
        if (previous == 0) slots[section] = entry.value;
        previous = section;
      }
    }
    final order = slots.keys.toList()..sort();
    _check(SchedulePreferences.ordered(order.map((key) => slots[key]!)));
  }
}

void _widgets(_Json value) {
  _fields(value, {
    'palette',
    'opacity',
    'tomorrow',
    'font',
    'radius',
    'mode',
    'weather',
    'tasks',
  });
  final palette = value['palette'] as String;
  _check(
    palette == 'system' ||
        palette == 'dark' ||
        AppPalette.values.any(
          (p) => [p.name, 'auto:${p.name}', 'dark:${p.name}'].contains(palette),
        ),
  );
  _range(value['opacity'], 0, 100);
  _range(value['font'], 80, 130);
  _check(
    value['radius'] is int && WidgetOptions.radii.contains(value['radius']),
  );
  _check(const {'card', 'text', 'image'}.contains(value['mode']));
  for (final key in ['tomorrow', 'weather', 'tasks']) {
    _check(value[key] is bool);
  }
}
