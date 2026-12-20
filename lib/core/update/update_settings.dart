import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/update_service.dart';

class UpdateSettings {
  UpdateSettings(this._prefs);
  final SharedPreferences _prefs;
  static final changes = ValueNotifier(0);
  static Future<UpdateSettings> load() async =>
      UpdateSettings(await SharedPreferences.getInstance());

  bool get automatic => _prefs.getBool('update.automatic') ?? true;
  int? get skipped => _prefs.getInt('update.skipped');
  UpdateRoute get route => UpdateRoute.parse(_prefs.getString('update.route'));
  bool shouldPrompt(int code) => automatic && skipped != code;

  Future<void> _save(Future<bool> operation) async {
    await operation;
    changes.value++;
  }

  Future<void> setAutomatic(bool enabled) =>
      _save(_prefs.setBool('update.automatic', enabled));
  Future<void> skip(int? versionCode) => _save(
    versionCode == null
        ? _prefs.remove('update.skipped')
        : _prefs.setInt('update.skipped', versionCode),
  );
  Future<void> select(UpdateRoute route) =>
      _save(_prefs.setString('update.route', route.host));

  UpdateInfo? get cached {
    final value = _prefs.getString('update.release');
    if (value == null) return null;
    try {
      return UpdateInfo.fromJson(jsonDecode(value) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<UpdateInfo> fetch(
    UpdateService service,
    InstalledVersion current,
  ) async {
    final info = await service.fetchLatest(
      route: route,
      minimumCode: current.code,
      cached: cached,
    );
    final latest = cached;
    if (latest != null && latest.versionCode > info.versionCode) return latest;
    await _prefs.setString('update.release', jsonEncode(info.toJson()));
    return info;
  }
}
