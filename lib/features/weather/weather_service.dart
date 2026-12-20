import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:campus_bridge/campus_bridge.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart'
    show WidgetsBinding, WidgetsFlutterBinding;
import 'package:home_widget/home_widget.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/widgets/ios_widgets.dart';

enum Sky {
  clear('晴'),
  mostlyClear('晴间多云'),
  cloudy('多云'),
  overcast('阴'),
  fog('雾'),
  drizzle('毛毛雨'),
  rain('雨'),
  heavyRain('大雨'),
  freezingRain('冻雨'),
  snow('雪'),
  showers('阵雨'),
  storm('雷雨'),
  unknown('天气未知');

  const Sky(this.label);
  final String label;

  static Sky fromCode(Object? code) => switch (code) {
    0 => clear,
    1 => mostlyClear,
    2 => cloudy,
    3 => overcast,
    45 || 48 => fog,
    51 || 53 || 55 => drizzle,
    56 || 57 || 66 || 67 => freezingRain,
    61 || 63 => rain,
    65 || 82 => heavyRain,
    71 || 73 || 75 || 77 || 85 || 86 => snow,
    80 || 81 => showers,
    95 || 96 || 99 => storm,
    _ => unknown,
  };
}

typedef ForecastHour = ({
  DateTime time,
  double temperature,
  int? rain,
  Sky sky,
});
typedef ForecastDay = ({
  DateTime date,
  double low,
  double high,
  int? rain,
  Sky sky,
});

class CampusForecast {
  const CampusForecast._({
    required this.fetchedAt,
    required this.observedAt,
    required this.temperature,
    required this.feelsLike,
    required this.humidity,
    required this.wind,
    required this.daylight,
    required this.sky,
    required this.hours,
    required this.days,
  });

  final DateTime fetchedAt;
  final DateTime observedAt;
  final double temperature;
  final double? feelsLike;
  final int? humidity;
  final double? wind;
  final bool daylight;
  final Sky sky;
  final List<ForecastHour> hours;
  final List<ForecastDay> days;

  // All calendar values use the same local wall clock as TodayAgenda. The
  // forecast explicitly requests Shanghai time, including midnight boundaries.
  bool freshAt(DateTime now) {
    final age = now.difference(fetchedAt);
    final observationAge = now.difference(observedAt);
    return !age.isNegative &&
        age < const Duration(hours: 1) &&
        !observationAge.isNegative &&
        observationAge < const Duration(minutes: 75) &&
        days.first.date == DateTime(now.year, now.month, now.day);
  }

  bool usableAt(DateTime now) =>
      !now.isBefore(fetchedAt) &&
      !now.isBefore(observedAt) &&
      now.difference(observedAt) < const Duration(days: 1);

  static double? _number(Object? value, int min, int max) =>
      value is num && value.isFinite && value >= min && value <= max
      ? value.toDouble()
      : null;

  static double? _temperature(Object? value) => _number(value, -90, 65);
  static int? _percent(Object? value) => _number(value, 0, 100)?.round();

  factory CampusForecast.parse(Map<String, dynamic> json, DateTime fetchedAt) {
    final current = json['current'] as Map;
    final observed = DateTime.parse(current['time'] as String);
    final temperature = _temperature(current['temperature_2m']);
    if (temperature == null ||
        json['utc_offset_seconds'] != 28800 ||
        observed.isUtc) {
      throw const FormatException('Invalid campus weather');
    }
    final day = DateTime(observed.year, observed.month, observed.day);
    final daily = json['daily'] as Map;
    final hourly = json['hourly'] as Map;
    Object? item(Map section, String key, int i) {
      final values = section[key];
      return values is List && i < values.length ? values[i] : null;
    }

    final days = <ForecastDay>[];
    for (var i = 0; i < 2; i++) {
      final date = DateTime.tryParse('${item(daily, 'time', i)}');
      final low = _temperature(item(daily, 'temperature_2m_min', i));
      final high = _temperature(item(daily, 'temperature_2m_max', i));
      if (date == null ||
          date != day.add(Duration(days: i)) ||
          low == null ||
          high == null ||
          low > high) {
        throw const FormatException('Invalid daily forecast');
      }
      days.add((
        date: date,
        low: low,
        high: high,
        rain: _percent(item(daily, 'precipitation_probability_max', i)),
        sky: Sky.fromCode(item(daily, 'weather_code', i)),
      ));
    }
    final hours = <ForecastHour>[];
    for (var i = 0; i < 48; i++) {
      final time = DateTime.tryParse('${item(hourly, 'time', i)}');
      final value = _temperature(item(hourly, 'temperature_2m', i));
      if (time == null ||
          time != day.add(Duration(hours: i)) ||
          value == null) {
        continue;
      }
      hours.add((
        time: time,
        temperature: value,
        rain: _percent(item(hourly, 'precipitation_probability', i)),
        sky: Sky.fromCode(item(hourly, 'weather_code', i)),
      ));
    }
    if (hours.isEmpty) throw const FormatException('Missing hourly forecast');
    return CampusForecast._(
      fetchedAt: fetchedAt,
      observedAt: observed,
      temperature: temperature,
      feelsLike: _temperature(current['apparent_temperature']),
      humidity: _percent(current['relative_humidity_2m']),
      wind: _number(current['wind_speed_10m'], 0, 500),
      daylight: current['is_day'] != 0,
      sky: Sky.fromCode(current['weather_code']),
      days: List.unmodifiable(days),
      hours: List.unmodifiable(hours),
    );
  }
}

Future<bool> _widgetsNeedWeather() async {
  try {
    final demand = await backgroundChannel.invokeMapMethod<String, dynamic>(
      'weatherDemand',
    );
    return demand?['widget'] == true;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}

/// Used on resume and by the existing periodic worker, even without a dorm room.
Future<void> refreshWeatherIfNeeded({
  WeatherService? service,
  DateTime? now,
}) async {
  if (!await _widgetsNeedWeather()) return;
  final weather = service ?? WeatherService.shared;
  final owner = Object();
  weather.setActive(owner, true);
  try {
    await weather.update(now ?? DateTime.now());
  } finally {
    weather.setActive(owner, false);
  }
}

class WeatherService extends ChangeNotifier {
  WeatherService({required this.createClient, bool? publishWidgets})
    : _publishWidgets =
          publishWidgets ?? (!kIsWeb && (Platform.isAndroid || Platform.isIOS));
  final http.Client? Function() createClient;
  final bool _publishWidgets;

  static final shared = WeatherService(
    createClient: () {
      // Test bindings never start real requests.
      if (kDebugMode && WidgetsBinding.instance is! WidgetsFlutterBinding) {
        return null;
      }
      return http.Client();
    },
  );
  final _owners = <Object>{};
  void setActive(Object owner, bool active) {
    if (active) {
      _owners.add(owner);
    } else if (_owners.remove(owner) && _owners.isEmpty && busy) {
      stop();
    }
  }

  // 福建师范大学协和学院，福州市闽侯上街大学城学府南路 68 号。
  // 坐标取上街镇公开坐标 26.07776, 119.19905 作天气网格近似
  // (https://zh.wikipedia.org/wiki/%E4%B8%8A%E8%A1%97%E9%95%87)，
  // TODO(实测): 换校园中心精确坐标。
  static final endpoint = Uri.https('api.open-meteo.com', '/v1/forecast', {
    'latitude': '26.078',
    'longitude': '119.199',
    'timezone': 'Asia/Shanghai',
    'forecast_days': '2',
    'current': 'temperature_2m,apparent_temperature,weather_code,relative_humidity_2m,wind_speed_10m,is_day',
    'hourly': 'temperature_2m,precipitation_probability,weather_code',
    'daily': 'temperature_2m_min,temperature_2m_max,weather_code,precipitation_probability_max',
  });
  static const cacheKey = 'campus_weather_cuc_v1';
  CampusForecast? _forecast;
  SharedPreferences? _prefs;
  DateTime? _failedAt;
  Future<void>? _pending;
  http.Client? _client;
  int _generation = 0;
  bool _busy = false;
  bool get busy => _busy;
  bool get failed => _failedAt != null;
  CampusForecast? forecastAt(DateTime now) =>
      _forecast?.usableAt(now) == true ? _forecast : null;

  static const _requestKey = '$cacheKey.request';
  static const cacheKeys = [cacheKey, _requestKey];

  Future<void> clearCache() => withCacheLock(() async {
    if (busy) throw StateError('天气正在刷新');
    final prefs = await SharedPreferences.getInstance();
    for (final key in cacheKeys) {
      if (!await prefs.remove(key)) throw StateError('天气缓存清理失败');
    }
    _forecast = null;
    _failedAt = null;
    await _publish('');
    notifyListeners();
  });

  static const _provider =
      'com.cuc.newclass.widget.CampusWeatherWidgetProvider';

  Future<void> _publish(String raw) async {
    if (!_publishWidgets) return;
    try {
      if (!kIsWeb && Platform.isIOS) {
        await IOSWidgetBridge.publish(cacheKey, raw);
        return;
      }
      if (await HomeWidget.getWidgetData<String>(cacheKey) == raw) return;
      if (await HomeWidget.saveWidgetData<String>(cacheKey, raw) != true) {
        return;
      }
      if (await _widgetsNeedWeather()) {
        await HomeWidget.updateWidget(qualifiedAndroidName: _provider);
      }
    } catch (_) {
      // The widget host is optional. Keep the in-app forecast usable.
    }
  }

  // WorkManager has a separate Dart isolate. Re-read its cache and reserve a
  // short request window atomically, without holding the app lock over HTTP.
  Future<bool> _prepare(DateTime now, int generation, bool force) async {
    try {
      return await withCacheLock(() async {
        final prefs = _prefs = await SharedPreferences.getInstance();
        if (identical(this, shared)) await prefs.reload();
        if (_generation != generation) return false;
        final raw = prefs.getString(cacheKey);
        if (raw != null) {
          try {
            final cached = jsonDecode(raw);
            final result = CampusForecast.parse(
              cached['data'],
              DateTime.parse(cached['fetchedAt']),
            );
            if (result.usableAt(now)) {
              _forecast = result;
              if (result.freshAt(now)) {
                _failedAt = null;
                await _publish(raw);
                if (!force) return false;
              }
            }
          } catch (_) {
            // An invalid cache must never prevent a fresh request.
          }
        }
        if (identical(this, shared)) {
          final stamp = DateTime.now().millisecondsSinceEpoch;
          final elapsed = stamp - (prefs.getInt(_requestKey) ?? 0);
          if (!force && elapsed >= 0 && elapsed < 10000) return false;
          await prefs.setInt(_requestKey, stamp);
        }
        return true;
      });
    } catch (_) {
      return true; // Missing preferences or platform bridge: use memory only.
    }
  }

  Future<void> _save(DateTime now, Map<String, dynamic> data) async {
    final raw = jsonEncode({'fetchedAt': now.toIso8601String(), 'data': data});
    try {
      await _prefs?.setString(cacheKey, raw);
    } catch (_) {
      // The live forecast remains usable when the device cannot persist it.
    }
    await _publish(raw);
  }

  bool _due(DateTime now) {
    if (_forecast?.freshAt(now) == true) return false;
    final sinceFailure = _failedAt == null ? null : now.difference(_failedAt!);
    return sinceFailure == null ||
        sinceFailure.isNegative ||
        sinceFailure >= const Duration(minutes: 15);
  }

  Future<void> update(DateTime now, {bool force = false}) {
    if (_busy) return _pending ?? Future.value();
    if (!force && !_due(now)) return Future.value();
    return _pending = _update(now, force);
  }

  Future<void> _update(DateTime now, bool force) async {
    final generation = ++_generation;
    _busy = true;
    notifyListeners();
    try {
      if (!await _prepare(now, generation, force) ||
          generation != _generation) {
        return;
      }
      if (_forecast != null) notifyListeners();
      final client = _client = createClient();
      if (client == null) return;
      final response = await client
          .get(endpoint)
          .timeout(const Duration(seconds: 8));
      if (generation != _generation) return;
      if (response.statusCode != 200) {
        throw const FormatException('Weather unavailable');
      }
      final data =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      final result = CampusForecast.parse(data, now);
      if (!result.freshAt(now)) throw const FormatException('Outdated weather');
      _forecast = result;
      _failedAt = null;
      await _save(now, data);
    } catch (_) {
      if (generation == _generation) _failedAt = now;
    } finally {
      if (generation == _generation) {
        _client?.close();
        _client = null;
        _busy = false;
        notifyListeners();
      }
    }
  }

  void stop() {
    _generation++;
    _client?.close();
    _client = null;
    _busy = false;
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
