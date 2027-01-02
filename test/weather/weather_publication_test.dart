import 'dart:async';

import 'package:campus_bridge/campus_bridge.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:newclass/features/weather/weather_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'campus_weather_test.dart' show monday, cache, success;

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const widget = MethodChannel('home_widget');
  final calls = <MethodCall>[];
  var wantsWidget = false;
  String? raw;

  setUp(() {
    calls.clear();
    raw = null;
    wantsWidget = false;
    SharedPreferences.setMockInitialValues({});
    messenger.setMockMethodCallHandler(backgroundChannel, (call) async {
      expect(call.method, 'weatherDemand');
      return {'widget': wantsWidget};
    });
    messenger.setMockMethodCallHandler(widget, (call) async {
      calls.add(call);
      if (call.method == 'getWidgetData') return raw;
      if (call.method == 'saveWidgetData') {
        raw = call.arguments['data'] as String;
      }
      return true;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(backgroundChannel, null);
    messenger.setMockMethodCallHandler(widget, null);
  });

  test('a widget alone requests data and shares one request with the agenda and briefing', () async {
    final response = Completer<http.Response>();
    var requests = 0;
    final service = WeatherService(
      publishWidgets: true,
      createClient: () => MockClient((_) {
        requests++;
        return response.future;
      }),
    );
    addTearDown(service.dispose);
    await refreshWeatherIfNeeded(service: service, now: monday);
    expect(requests, 0);
    wantsWidget = true;
    final worker = refreshWeatherIfNeeded(service: service, now: monday);
    await Future<void>.delayed(Duration.zero);
    expect(requests, 1);
    final first = Object();
    final second = Object();
    service.setActive(first, true);
    service.setActive(second, true);
    final agenda = service.update(monday);
    final card = service.update(monday);
    service.setActive(first, false);
    expect(service.busy, isTrue);
    response.complete(success(monday));
    await Future.wait([worker, agenda, card]);
    expect(requests, 1);
    final prefs = await SharedPreferences.getInstance();
    expect(raw, cache(monday));
    expect(prefs.getString(WeatherService.cacheKey), raw);
    expect(calls.map((c) => c.method), [
      'getWidgetData',
      'saveWidgetData',
      'updateWidget',
    ]);
    expect(calls[1].arguments['id'], 'campus_weather_cuc_v1');
    expect(
      calls.last.arguments['qualifiedAndroidName'],
      'com.cuc.newclass.widget.CampusWeatherWidgetProvider',
    );
  });

  test('fresh pre-upgrade cache reaches in-app cards without fetching or refreshing absent widgets', () async {
    SharedPreferences.setMockInitialValues({
      WeatherService.cacheKey: cache(monday),
    });
    var requests = 0;
    for (var i = 0; i < 2; i++) {
      final service = WeatherService(
        publishWidgets: true,
        createClient: () {
          requests++;
          return null;
        },
      );
      addTearDown(service.dispose);
      await service.update(monday);
      expect(service.forecastAt(monday)?.freshAt(monday), isTrue);
    }
    expect(requests, 0);
    expect(raw, cache(monday));
    expect(calls.map((c) => c.method), [
      'getWidgetData',
      'saveWidgetData',
      'getWidgetData',
    ]);
  });

  test('a failed update cannot republish an expired forecast or overwrite the widget cache', () async {
    SharedPreferences.setMockInitialValues({
      WeatherService.cacheKey: cache(monday),
    });
    wantsWidget = true;
    final service = WeatherService(
      publishWidgets: true,
      createClient: () => MockClient((_) async => http.Response('bad', 503)),
    );
    addTearDown(service.dispose);
    await refreshWeatherIfNeeded(
      service: service,
      now: monday.add(const Duration(hours: 1)),
    );
    expect(service.failed, isTrue);
    expect(calls, isEmpty);
  });
}
