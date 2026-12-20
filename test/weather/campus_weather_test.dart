import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/schedule/today_agenda.dart';
import 'package:newclass/features/weather/campus_weather.dart';
import 'package:newclass/features/weather/weather_advice.dart';
import 'package:newclass/features/weather/weather_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

final monday = DateTime(2026, 12, 14, 7, 30);

Map<String, dynamic> responseData(DateTime now) {
  final day = DateTime(now.year, now.month, now.day);
  String time(DateTime d) => d.toIso8601String().substring(0, 16);
  return {
    'utc_offset_seconds': 28800,
    'current': {
      'time': time(now),
      'temperature_2m': 19.4,
      'apparent_temperature': 18,
      'relative_humidity_2m': 55,
      'wind_speed_10m': 10,
      'weather_code': 0,
      'is_day': 1,
    },
    'daily': {
      'time': [
        for (var i = 0; i < 2; i++)
          time(day.add(Duration(days: i))).substring(0, 10),
      ],
      'temperature_2m_min': [8, 2],
      'temperature_2m_max': [26, 18],
      'weather_code': [61, 3],
      'precipitation_probability_max': [90, 30],
    },
    'hourly': {
      'time': [for (var i = 0; i < 48; i++) time(day.add(Duration(hours: i)))],
      'temperature_2m': List<num?>.filled(48, 19)
        ..[14] = 32
        ..[20] = 9
        ..[32] = 6,
      'precipitation_probability': List<int?>.filled(48, 0)..[8] = 90,
      'weather_code': List<int>.filled(48, 0)..[8] = 61,
    },
  };
}

http.Response success(DateTime time) =>
    http.Response(jsonEncode(responseData(time)), 200);

TodayAgenda schedule(DateTime now, {bool unknown = false}) {
  Course course(String name, int day, int section, String time) => Course(
    name: name,
    day: day,
    sections: [section],
    weeks: [1],
    timeRange: unknown ? '' : time,
  );
  return TodayAgenda(
    schedule: ScheduleData(
      semester: '1',
      timeModeId: '',
      weekdays: ScheduleData.weekdayNames,
      slots: const [],
      courses: [
        course('数学', 1, 1, '08:00-09:40'),
        course('大学体育', 1, 5, '14:00-15:40'),
        course('英语', 1, 9, '18:30-20:15'),
        course('物理', 2, 1, '08:30-10:00'),
      ],
      notes: const [],
      fetchedAt: monday,
    ),
    semesterStart: monday,
    now: now,
  );
}

String cache(DateTime time) => jsonEncode({
  'fetchedAt': time.toIso8601String(),
  'data': responseData(time),
});

Widget home(
  DateTime now, {
  bool active = true,
  bool compact = false,
  http.Client Function()? client,
  double scale = 1,
}) => MaterialApp(
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: CampusWeather(
          now: now,
          agenda: schedule(now),
          active: active,
          compact: compact,
          createClient: client,
        ),
      ),
    ),
  ),
);

class TrackedClient extends MockClient {
  TrackedClient(super.handler);
  bool closed = false;
  @override
  void close() {
    closed = true;
    super.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'compact weather opens the same forecast and marks stale readings',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        WeatherService.cacheKey: cache(monday),
      });
      http.Client create() => MockClient((_) async => http.Response('', 500));
      await tester.pumpWidget(home(monday, compact: true, client: create));
      await tester.pumpAndSettle();
      expect(find.text('19°'), findsOneWidget);
      expect(find.byIcon(Icons.wb_sunny_rounded), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('校园天气，福州 · 晴 19°.*降水 90%')),
        findsOneWidget,
      );
      expect(
        tester.getSize(find.byType(CampusWeather)).height,
        greaterThanOrEqualTo(48),
      );
      await tester.tap(find.text('19°'));
      await tester.pumpAndSettle();
      expect(find.text('课程与出行建议'), findsOneWidget);
      expect(find.text('Open-Meteo.com'), findsOneWidget);
      expect(find.text('CC BY 4.0'), findsOneWidget);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        home(
          monday.add(const Duration(hours: 1)),
          compact: true,
          client: create,
          scale: 2,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('过期'), findsOneWidget);
      expect(find.text('19°'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('timeout closes the transport and offers manual retry', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final pending = Completer<http.Response>();
    final client = TrackedClient((_) => pending.future);
    await tester.pumpWidget(home(monday, client: () => client));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
    expect(client.closed, isTrue);
    pending.complete(success(monday));
    await tester.pumpAndSettle();
    expect(find.text('校园天气'), findsOneWidget);
    await tester.tap(find.text('校园天气'));
    await tester.pumpAndSettle();
    expect(find.text('重试'), findsOneWidget);
  });
  test('WMO mapping and gaps preserve the original hourly timestamps', () {
    expect([0, 3, 45, 55, 61, 65, 67, 75, 80, 86, 96, 100].map(Sky.fromCode), [
      Sky.clear,
      Sky.overcast,
      Sky.fog,
      Sky.drizzle,
      Sky.rain,
      Sky.heavyRain,
      Sky.freezingRain,
      Sky.snow,
      Sky.showers,
      Sky.snow,
      Sky.storm,
      Sky.unknown,
    ]);
    final raw = responseData(monday);
    raw['hourly']['temperature_2m'][8] = null;
    raw['hourly']['precipitation_probability'][14] = 999;
    final parsed = CampusForecast.parse(raw, monday);
    expect(parsed.hours, hasLength(47));
    final tips = weatherAdvice(parsed, monday, schedule(monday)).join();
    expect(tips, isNot(contains('首课')));
    expect(tips, contains('体育课 14:00 · 32°'));
    expect(tips, isNot(contains('999%')));
  });

  test('uses first lesson, sports, evening dismissal, tomorrow morning and cooling', () {
    final parsed = CampusForecast.parse(responseData(monday), monday);
    final tips = weatherAdvice(parsed, monday, schedule(monday));
    expect(tips, hasLength(5));
    expect(tips[0], contains('今日首课 08:00 · 19° · 降水 90%'));
    expect(tips[0], contains('带伞'));
    expect(tips[1], contains('防暑'));
    expect(tips[2], contains('晚课结束 20:15 · 9°'));
    expect(tips[3], contains('明天早八 08:30 · 6°'));
    expect(tips[4], contains('下降约 8°'));
    for (final agenda in [null, schedule(monday, unknown: true)]) {
      expect(weatherAdvice(parsed, monday, agenda), [tips.last]);
    }
    final late = DateTime(2026, 12, 14, 21);
    expect(
      weatherAdvice(
        CampusForecast.parse(responseData(late), late),
        late,
        schedule(late),
      ),
      tips.skip(3),
    );
  });

  test(
    'expiry, clock reversal, old observations and date change suppress advice',
    () {
      final parsed = CampusForecast.parse(responseData(monday), monday);
      for (final instant in [
        monday.subtract(const Duration(seconds: 1)),
        monday.add(const Duration(hours: 1)),
      ]) {
        expect(weatherAdvice(parsed, instant, schedule(instant)), isEmpty);
      }
      final night = DateTime(2026, 12, 14, 23, 50);
      final midnight = DateTime(2026, 12, 15);
      expect(
        weatherAdvice(
          CampusForecast.parse(responseData(night), night),
          midnight,
          schedule(midnight),
        ),
        isEmpty,
      );
      expect(
        CampusForecast.parse(
          responseData(monday.subtract(const Duration(hours: 2))),
          monday,
        ).freshAt(monday),
        isFalse,
      );
      expect(parsed.usableAt(monday.add(const Duration(days: 1))), isFalse);
    },
  );

  test('only fixed location and forecast fields go to Open-Meteo, cache survives a new service', () async {
    SharedPreferences.setMockInitialValues({WeatherService.cacheKey: '{'});
    final requests = <Uri>[];
    final service = WeatherService(
      createClient: () => MockClient((request) async {
        requests.add(request.url);
        return success(monday);
      }),
    );
    addTearDown(service.dispose);
    await Future.wait([service.update(monday), service.update(monday)]);
    await service.update(monday.add(const Duration(minutes: 59)));
    final uri = requests.single;
    expect(uri.origin, 'https://api.open-meteo.com');
    expect(uri.path, '/v1/forecast');
    expect(
      uri.queryParameters.keys,
      unorderedEquals([
        'latitude',
        'longitude',
        'timezone',
        'forecast_days',
        'current',
        'daily',
        'hourly',
      ]),
    );
    expect(uri.queryParameters['latitude'], '32.466');
    expect(uri.queryParameters['longitude'], '119.935');
    expect(uri.queryParameters['timezone'], 'Asia/Shanghai');
    expect(uri.queryParameters['forecast_days'], '2');
    final second = WeatherService(createClient: service.createClient);
    addTearDown(second.dispose);
    await second.update(monday);
    expect(second.forecastAt(monday)?.temperature, 19.4);
    expect(requests, hasLength(1));
  });

  test('bad responses never replace cached data, automatic retries respect cooldown', () async {
    SharedPreferences.setMockInitialValues({
      WeatherService.cacheKey: cache(monday),
    });
    final later = monday.add(const Duration(hours: 2));
    final responses = [
      http.Response('', 503),
      http.Response('{}', 200),
      success(monday),
      http.Response(
        jsonEncode(responseData(later)..['utc_offset_seconds'] = 0),
        200,
      ),
      success(later),
    ];
    final service = WeatherService(
      createClient: () => MockClient((_) async => responses.removeAt(0)),
    );
    addTearDown(service.dispose);
    await service.update(later);
    await service.update(later.add(const Duration(minutes: 14)));
    expect(responses, hasLength(4));
    for (var i = 0; i < 3; i++) {
      await service.update(later, force: true);
      expect(service.failed, isTrue);
      expect(service.forecastAt(later)?.fetchedAt, monday);
    }
    await service.update(later.add(const Duration(minutes: 15)));
    expect(responses, isEmpty);
    expect(service.failed, isFalse);
    expect(
      service
          .forecastAt(later.add(const Duration(minutes: 15)))
          ?.freshAt(later.add(const Duration(minutes: 15))),
      isTrue,
    );
  });

  testWidgets(
    'inactive, hidden and paused states stop requests and ignore old responses',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final clients = <TrackedClient>[];
      final pending = Completer<http.Response>();
      http.Client create() {
        final client = TrackedClient(
          (_) => clients.length == 1
              ? pending.future
              : Future.value(success(monday)),
        );
        clients.add(client);
        return client;
      }

      Future<void> pump(bool active) async {
        await tester.pumpWidget(home(monday, active: active, client: create));
        await tester.pumpAndSettle();
      }

      await pump(false);
      expect(clients, isEmpty);
      await pump(true);
      await pump(true);
      expect(clients.single.closed, isFalse);
      await pump(false);
      expect(clients.single.closed, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await pump(true);
      expect(clients, hasLength(1));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      pending.complete(http.Response('', 500));
      await tester.pumpAndSettle();
      await pump(true);
      expect(clients, hasLength(2));
      expect(find.text('福州 · 晴 19°'), findsOneWidget);
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(
        navigator.push<void>(
          MaterialPageRoute(builder: (_) => const Scaffold()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        home(monday.add(const Duration(hours: 1)), client: create),
      );
      await tester.pumpAndSettle();
      expect(clients, hasLength(2));
      navigator.pop();
      await tester.pumpAndSettle();
      expect(clients, hasLength(3));
    },
  );

  testWidgets(
    'narrow card, sheet, both attribution links, expiry while open and retry',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        WeatherService.cacheKey: cache(monday),
      });
      await tester.binding.setSurfaceSize(const Size(320, 660));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final opened = <bool>[];
      const channel = MethodChannel('newclass/native');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'openWeatherSource');
        opened.add(call.arguments['license'] as bool);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      var calls = 0;
      final later = monday.add(const Duration(hours: 1));
      http.Client create() => MockClient(
        (_) async => ++calls == 1 ? http.Response('', 500) : success(later),
      );
      await tester.pumpWidget(home(monday, client: create, scale: 1.5));
      await tester.pumpAndSettle();
      expect(calls, 0);
      await tester.tap(find.text('Open-Meteo.com'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('福州 · 晴 19°'));
      await tester.pumpAndSettle();
      expect(find.text('课程与出行建议'), findsOneWidget);
      expect(find.textContaining('今日首课'), findsOneWidget);
      await tester.ensureVisible(find.text('CC BY 4.0'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('CC BY 4.0'));
      await tester.pumpAndSettle();
      expect(opened, [false, true]);
      await tester.pumpWidget(home(later, client: create));
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(find.textContaining('缓存已过期'), findsOneWidget);
      expect(find.text('课程与出行建议'), findsNothing);
      await tester.ensureVisible(find.byTooltip('刷新天气'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('刷新天气'));
      await tester.pumpAndSettle();
      expect(calls, 2);
      expect(find.text('课程与出行建议'), findsOneWidget);
      expect(find.textContaining('今日首课'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
