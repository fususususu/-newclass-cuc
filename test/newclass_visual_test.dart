// flutter test --no-pub --dart-define=UI_REVIEW=true test/newclass_visual_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/app.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/electricity_balance.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/schedule/schedule_preferences.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/data/electricity_api.dart';
import 'package:newclass/data/electricity_service.dart';
import 'package:newclass/data/schedule_service.dart';
import 'package:newclass/features/schedule/campus_cat.dart';
import 'package:newclass/features/schedule/schedule_layout.dart'
    show courseSwatches;
import 'package:newclass/features/tasks/task_model.dart';
import 'package:newclass/features/tasks/task_store.dart';
import 'package:newclass/features/weather/weather_service.dart';
import 'package:newclass/theme/appearance.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';
import 'weather/campus_weather_test.dart' show responseData;

const _review = bool.fromEnvironment('UI_REVIEW');
final _now = DateTime(2026, 10, 14, 9, 32);

Future<void> _loadFonts() async {
  final env = Platform.environment;
  final fonts = '${env['WINDIR'] ?? 'C:/Windows'}/Fonts/Noto Sans SC';
  final text = FontLoader('Roboto');
  for (final path in [
    env['REVIEW_CJK'] ?? '$fonts (TrueType).otf',
    if (env['REVIEW_CJK'] == null) '$fonts Medium (TrueType).otf',
    if (env['REVIEW_CJK_BOLD'] case final String bold)
      bold
    else if (env['REVIEW_CJK'] == null)
      '$fonts Bold (TrueType).otf',
  ]) {
    text.addFont(File(path).readAsBytes().then(ByteData.sublistView));
  }
  await text.load();
  final icons = FontLoader('MaterialIcons');
  icons.addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
  await icons.load();
}

ScheduleData _schedule() {
  const times = [
    '08:00-09:30',
    '09:50-11:20',
    '14:00-15:30',
    '15:50-17:20',
    '19:00-20:30',
  ];
  final slots = [
    for (final (i, time) in times.indexed)
      ScheduleSlot(
        label: '${2 * i + 1},${2 * i + 2}节',
        sections: [2 * i + 1, 2 * i + 2],
        timeRange: time,
      ),
  ];
  const subjects = [
    ('高等数学（上）', '教学楼 A302', 0),
    ('大学英语', '教学楼 B205', 1),
    ('计算机网络', '实验楼 403', 3),
    ('大学物理', '教学楼 A106', 2),
    ('大学体育', '田径场', 4),
    ('线性代数', '教学楼 B307', 6),
    ('程序设计', '实验楼 201', 7),
  ];
  // One row per weekday, with a subject index for each pair of periods.
  const days = [
    [0, 3, null, 2, null],
    [5, null, 6, null, 1],
    [null, 0, 1, 2, null],
    [3, null, 4, null, 6],
    [null, 5, 0, null, null],
  ];
  final weeks = List.generate(18, (i) => i + 1);
  return ScheduleData(
    semester: '2026-2027-1',
    timeModeId: 'review',
    weekdays: ScheduleData.weekdayNames,
    slots: slots,
    notes: const [],
    fetchedAt: _now,
    courses: [
      for (final (day, row) in days.indexed)
        for (final (i, subject) in row.indexed)
          if (subject != null)
            Course(
              name: subjects[subject].$1,
              room: subjects[subject].$2,
              colorValue: courseSwatches[subjects[subject].$3].$2,
              day: day + 1,
              sections: slots[i].sections,
              weeks: weeks,
              timeRange: times[i],
              timeLabel: slots[i].label,
            ),
    ],
  );
}

Future<void> _capture(WidgetTester tester, GlobalKey frame, String path) async {
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull, reason: path);
  if (!_review) return;
  final boundary =
      frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 3);
    try {
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('build/newclass-actual/$path.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(png!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (_review) setUpAll(_loadFonts);
  for (final brightness in Brightness.values) {
    testWidgets('newclass visual review ${brightness.name}', (tester) async {
      const safe = FakeViewPadding(top: 44, bottom: 24);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(414, 896)
        ..viewPadding = safe
        ..padding = safe;
      tester.platformDispatcher.platformBrightnessTestValue = brightness;
      final palette = appPalette.value;
      appPalette.value = 'sky';
      addTearDown(() {
        tester.view.reset();
        tester.platformDispatcher.clearPlatformBrightnessTestValue();
        appPalette.value = palette;
      });

      final weather = responseData(_now);
      weather['current']['temperature_2m'] = 22;
      weather['daily']['weather_code'] = [0, 0];
      weather['daily']['precipitation_probability_max'] = [0, 0];
      SharedPreferences.setMockInitialValues({
        SettingsStore.roomNoKey: '2612',
        WeatherService.cacheKey: jsonEncode({
          'fetchedAt': _now.toIso8601String(),
          'data': weather,
        }),
      });
      final store = SettingsStore(
        await SharedPreferences.getInstance(),
        FakeCredentialStore()
          ..account = '2026000000'
          ..password = 'sample',
      );
      await store.load();
      await store.saveSchedulePreferences(
        const SchedulePreferences(weekends: false),
      );
      store.balance = ElectricityBalance(degree: '76.38', fetchedAt: _now);
      final tasks = TaskStore.of(store);
      await tasks.save(
        tasks.session,
        TaskItem(
          id: 'report',
          title: '整理实验报告',
          due: _now.copyWith(hour: 20, minute: 0),
        ),
      );
      await store.saveSchedule(_schedule());
      await store.setSemesterStart(DateTime(2026, 8, 31));
      await WeatherService.shared.update(_now);
      expect(WeatherService.shared.forecastAt(_now)?.temperature, 22);

      final frame = GlobalKey();
      final widgets = WidgetPublisher(enabled: false);
      final client = MockClient(
        (request) async =>
            throw StateError('Unexpected request: ${request.url}'),
      );
      addTearDown(client.close);
      await http.runWithClient(() async {
        await tester.pumpWidget(
          RepaintBoundary(
            key: frame,
            child: NewClassApp(
              now: () => _now,
              store: store,
              widgets: widgets,
              enablePlatformServices: false,
              scheduleService: ScheduleService(store: store, widgets: widgets),
              electricityService: ElectricityService(
                store: store,
                widgets: widgets,
                api: ElectricityApi(client: client),
              ),
            ),
          ),
        );
        await _capture(tester, frame, '${brightness.name}/today');
        expect(find.byType(CampusCat), findsWidgets);
        expect(find.text('整理实验报告'), findsOneWidget);
        expect(find.text('今晚 20:00'), findsOneWidget);
        for (final (page, marker) in [
          ('week', '第 7 周'),
          ('study', '今日到期 1 项'),
          ('campus', '校园地图'),
          ('settings', '教务登录'),
        ]) {
          await tester.tap(find.byKey(ValueKey('main-$page')));
          await _capture(tester, frame, '${brightness.name}/$page');
          expect(find.text(marker), findsOneWidget);
        }
        await tester.pumpWidget(const SizedBox.shrink());
      }, () => client);
    });
  }
}
