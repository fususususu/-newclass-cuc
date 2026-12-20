import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/features/schedule/schedule_export.dart';
import 'package:newclass/features/wallpaper/wallpaper.dart';
import 'package:newclass/features/wallpaper/wallpaper_painter.dart';
import 'package:newclass/theme/app_background.dart';
import 'package:newclass/theme/app_theme.dart';
import 'package:newclass/theme/appearance.dart';
import 'package:newclass/theme/background_settings.dart';
import 'package:newclass/theme/palette.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

const _channel = MethodChannel('newclass/wallpaper');
const _export = MethodChannel('newclass/native');
const _name = '73984102-6072-4568-ad7a-9bfb462c13be.jpg';
const _style = BackgroundStyle(x: 0, y: .4, zoom: 1.5, opacity: .6, blur: 4);
const _lesson = Course(
  name: '实验课',
  day: 1,
  sections: [1, 2],
  weeks: [1],
  room: 'A102',
);
final _start = DateTime(2026, 9, 7);
final _data = ScheduleData(
  semester: '2026-2027-1',
  timeModeId: '',
  weekdays: [],
  slots: [],
  courses: [
    _lesson,
    _lesson.copyWith(name: '并行课程', sections: [1, 2, 3]),
    _lesson.copyWith(name: '周日', day: 7, sections: [9, 10]),
  ],
  notes: [],
  fetchedAt: _start,
  weekCount: 2,
);

Future<Uint8List> _splitImage() async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder)
    ..drawColor(Colors.black, BlendMode.src)
    ..drawRect(
      const Rect.fromLTWH(32, 0, 32, 32),
      Paint()..color = Colors.white,
    );
  final picture = recorder.endRecording();
  final image = await picture.toImage(64, 32);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return Uint8List.sublistView(data!);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late SharedPreferences prefs;
  late SettingsStore store;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    store = SettingsStore(prefs, FakeCredentialStore());
    appPalette.value = 'cream';
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(_channel, null);
    messenger.setMockMethodCallHandler(_export, null);
    await prefs.clear();
    await loadAppBackground();
    store.dispose();
  });
  test(
    'restore rejects nonnumeric parameters and bounds valid crop values',
    () {
      expect(
        BackgroundStyle.fromJson(_style.toJson()).toJson(),
        _style.toJson(),
      );
      final style = BackgroundStyle.fromJson({
        'x': -1,
        'y': double.nan,
        'zoom': 8,
        'brightness': -8,
        'blur': 'bad',
        'opacity': 4,
        'enabled': 'true',
      });
      expect(style.enabled, isFalse);
      expect(
        [
          style.x,
          style.y,
          style.zoom,
          style.brightness,
          style.blur,
          style.opacity,
        ],
        [0, .5, 4, -1, 0, 1],
      );
      const image = Size(600, 400), view = Size(180, 360);
      const initial = BackgroundStyle();
      expect(initial.crop(image, view), const Rect.fromLTWH(200, 0, 200, 400));
      final moved = initial.transform(
        image,
        view,
        const Offset(90, 180),
        const Offset(180, 180),
        2,
      );
      expect(moved.crop(image, view), const Rect.fromLTWH(200, 100, 100, 200));
      final edge = moved.transform(
        image,
        view,
        Offset.zero,
        const Offset(-5000, -5000),
        5,
      );
      expect(edge.crop(image, view).bottomRight, const Offset(600, 400));
    },
  );

  test(
    'contrast uses the visible crop and brightness across all six palettes',
    () async {
      final photo = await BackgroundPhoto.decode(await _splitImage());
      addTearDown(photo.image.dispose);
      const view = Size(1080, 2160);
      expect(photo.contrast(_style, view).mode, Brightness.dark);
      expect(
        photo.contrast(_style.copyWith(x: 1), view).mode,
        Brightness.light,
      );
      expect(
        photo.contrast(_style.copyWith(brightness: .8), view).mode,
        Brightness.light,
      );
      expect(
        photo.contrast(_style.copyWith(x: 1, brightness: -.9), view).mode,
        Brightness.dark,
      );
      for (final palette in AppPalette.values) {
        appPalette.value = palette.name;
        for (final mode in Brightness.values) {
          final base = mode == Brightness.light
              ? AppTheme.dark(palette.name)
              : AppTheme.light(palette.name);
          final adjusted = backgroundTheme(base, mode, .6);
          final colors = adjusted.colorScheme;
          expect(colors.surface, Colors.transparent);
          expect(colors.surfaceContainerLowest.a, closeTo(.6, .001));
          expect(
            colors.primary,
            (mode == Brightness.light
                    ? AppTheme.light(palette.name)
                    : AppTheme.dark(palette.name))
                .colorScheme
                .primary,
          );
          expect(
            colors.onSurface,
            mode == Brightness.dark ? Colors.white : Colors.black,
          );
          expect(base.colorScheme.surface.a, 1);
        }
      }
    },
  );

  test('private picker, apply, restart, disable, and remove use only the saved UUID', () async {
    final bytes = await _splitImage();
    final actions = <String>[];
    messenger.setMockMethodCallHandler(_channel, (call) async {
      actions.add(call.method);
      switch (call.method) {
        case 'pick':
          return bytes;
        case 'store':
          expect(call.arguments, bytes);
          return _name;
        case 'read':
          expect(call.arguments, _name);
          return bytes;
        case 'delete':
          expect(call.arguments, _name);
          expect(
            jsonDecode(prefs.getString(appBackgroundKey)!),
            isNot(contains('image')),
          );
          return null;
        default:
          throw StateError(call.method);
      }
    });
    final picked = (await BackgroundPhoto.pick())!;
    expect(appBackground.value.active, isFalse);
    await saveAppBackground(BackgroundSettings(photo: picked, style: _style));
    picked.image.dispose();
    expect(jsonDecode(prefs.getString(appBackgroundKey)!), {
      ..._style.toJson(),
      'image': _name,
    });
    await loadAppBackground();
    expect(appBackground.value.active, isTrue);
    expect(appBackground.value.style.toJson(), _style.toJson());
    await saveAppBackground(
      BackgroundSettings(
        photo: appBackground.value.photo,
        style: _style.copyWith(enabled: false),
      ),
    );
    expect(appBackground.value.active, isFalse);
    expect(appBackground.value.photo!.name, _name);
    await saveAppBackground(const BackgroundSettings());
    expect(actions, ['pick', 'store', 'read', 'delete']);
  });

  test(
    'missing or corrupt photo never blocks startup or reads an arbitrary path',
    () async {
      final reads = <String>[];
      messenger.setMockMethodCallHandler(_channel, (call) async {
        reads.add(call.arguments as String);
        return Uint8List(8);
      });
      for (final value in [
        'not json',
        jsonEncode({'image': '../$_name'}),
        jsonEncode({'image': _name, 'enabled': true}),
      ]) {
        await prefs.setString(appBackgroundKey, value);
        await loadAppBackground();
        expect(appBackground.value.active, isFalse);
      }
      expect(reads, [_name]);
    },
  );

  test('wallpapers are portrait PNGs with different safe areas and no private lesson notes', () async {
    final photo = await BackgroundPhoto.decode(await _splitImage());
    addTearDown(photo.image.dispose);
    final size = wallpaperSize(const Size(720, 360));
    Future<Uint8List> render(WallpaperTarget target, ScheduleData data) =>
        scheduleWallpaperImage(
          WallpaperPainter(
            target: target,
            data: data,
            start: _start,
            week: 1,
            palette: AppPalette.mint,
            mode: Brightness.light,
            photo: photo,
            style: _style,
          ),
          size,
        );
    final lock = await render(WallpaperTarget.lock, _data);
    final home = await render(WallpaperTarget.home, _data);
    expect(lock.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
    expect(ByteData.sublistView(lock).getUint32(16), 1080);
    expect(ByteData.sublistView(lock).getUint32(20), 2160);
    expect(home, isNot(equals(lock)));
    final edited = ScheduleData.fromJson({
      ..._data.toJson(),
      'courses': [
        for (final course in _data.courses)
          course.copyWith(note: '私密备注', teacher: '教师').toJson(),
      ],
    });
    expect(await render(WallpaperTarget.home, edited), home);
    expect(
      () => scheduleWallpaperImage(
        const PhotoPainterPlaceholder(),
        const Size(6000, 6000),
      ),
      throwsArgumentError,
    );
  });

  Future<void> show(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 700);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: store,
        child: MaterialApp(
          theme: AppTheme.dark('mono'),
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.4)),
              child: const WallpaperPage(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'cancelled picker leaves theme intact and no schedule disables export',
    (tester) async {
      messenger.setMockMethodCallHandler(_channel, (call) async => null);
      await show(tester);
      await tester.ensureVisible(find.text('选择图片'));
      await tester.tap(find.text('选择图片'));
      await tester.pumpAndSettle();
      expect(find.text('更换图片'), findsNothing);
      await tester.ensureVisible(find.text('锁屏'));
      await tester.tap(find.text('锁屏'));
      await tester.pumpAndSettle();
      expect(find.text('请先同步课表或添加课程'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      expect(tester.takeException(), isNull);
      expect(prefs.containsKey(appBackgroundKey), isFalse);
    },
  );
  test(
    'a failed replacement keeps the last private file and active style',
    () async {
      final bytes = await _splitImage();
      final previous = jsonEncode({..._style.toJson(), 'image': _name});
      await prefs.setString(appBackgroundKey, previous);
      final calls = <String>[];
      messenger.setMockMethodCallHandler(_channel, (call) async {
        calls.add(call.method);
        if (call.method == 'read') return bytes;
        throw PlatformException(code: 'full');
      });
      await loadAppBackground();
      final draft = await BackgroundPhoto.decode(bytes);
      addTearDown(draft.image.dispose);
      await expectLater(
        saveAppBackground(BackgroundSettings(photo: draft)),
        throwsA(isA<PlatformException>()),
      );
      expect(calls, ['read', 'store']);
      expect(prefs.getString(appBackgroundKey), previous);
      expect(appBackground.value.photo?.name, _name);
      expect(appBackground.value.style.zoom, _style.zoom);
    },
  );

  test(
    'failed cleanup is reported after committing the new settings',
    () async {
      final bytes = await _splitImage();
      await prefs.setString(
        appBackgroundKey,
        jsonEncode({..._style.toJson(), 'image': _name}),
      );
      messenger.setMockMethodCallHandler(_channel, (call) async {
        if (call.method == 'read') return bytes;
        expect(call.method, 'delete');
        throw PlatformException(code: 'image');
      });
      await loadAppBackground();
      expect(await saveAppBackground(const BackgroundSettings()), isFalse);
      expect(appBackground.value.photo, isNull);
      expect(
        jsonDecode(prefs.getString(appBackgroundKey)!),
        isNot(contains('image')),
      );
    },
  );

  testWidgets(
    'changing an active crop updates local shell contrast without remounting',
    (tester) async {
      final image = (await tester.runAsync(
        () async => BackgroundPhoto.decode(await _splitImage(), name: _name),
      ))!;
      addTearDown(image.image.dispose);
      final key = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light('mint'),
          home: AppBackground(
            child: Scaffold(body: SizedBox(key: key)),
          ),
        ),
      );
      final element = key.currentContext!;
      expect(Theme.of(element).brightness, Brightness.light);
      await saveAppBackground(
        BackgroundSettings(photo: image, style: _style.copyWith(zoom: 3)),
      );
      await tester.pump();
      expect(Theme.of(element).brightness, Brightness.dark);
      expect(Theme.of(element).scaffoldBackgroundColor, Colors.transparent);
      expect(
        find.byWidgetPredicate(
          (widget) => widget is CustomPaint && widget.painter is PhotoPainter,
        ),
        findsOneWidget,
      );
      await saveAppBackground(
        BackgroundSettings(
          photo: image,
          style: _style.copyWith(enabled: false),
        ),
      );
      await tester.pump();
      expect(key.currentContext, same(element));
      expect(Theme.of(element).scaffoldBackgroundColor.a, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'desktop save forwards a PNG to the existing Android channel and reports cancellation',
    (tester) async {
      store.schedule = _data;
      store.semesterStart = SemesterCalendar.mondayOf(DateTime.now());
      await show(tester);
      await tester.tap(find.text('桌面'));
      await tester.pumpAndSettle();
      final export = tester
          .widget<FilledButton>(find.byType(FilledButton))
          .onPressed!;
      final call = await tester.runAsync(() async {
        final request = Completer<MethodCall>();
        messenger.setMockMethodCallHandler(_export, (call) async {
          request.complete(call);
          return false;
        });
        export();
        return request.future.timeout(const Duration(seconds: 10));
      });
      await tester.pumpAndSettle();
      expect(call!.method, 'saveExport');
      expect(call.arguments['name'], '第1周课表-桌面壁纸.png');
      expect((call.arguments['bytes'] as Uint8List).take(8), [
        137,
        80,
        78,
        71,
        13,
        10,
        26,
        10,
      ]);
      expect(find.text('已取消保存'), findsOneWidget);
      expect(prefs.containsKey(appBackgroundKey), isFalse);
    },
  );

  testWidgets(
    'switching wallpaper targets and weeks updates preview and export state',
    (tester) async {
      store.schedule = _data;
      store.semesterStart = SemesterCalendar.mondayOf(DateTime.now());
      await show(tester);
      for (final target in WallpaperTarget.values) {
        await tester.tap(find.text(target.label));
        await tester.pumpAndSettle();
        expect(find.text('导出${target.label}壁纸'), findsOneWidget);
        expect(
          tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
          isNotNull,
        );
        expect(tester.takeException(), isNull);
      }
      await tester.ensureVisible(find.byTooltip('下一周'));
      await tester.tap(find.byTooltip('下一周'));
      await tester.pumpAndSettle();
      expect(find.text('这周没有课程，请切换周次'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
    },
  );
}

class PhotoPainterPlaceholder extends CustomPainter {
  const PhotoPainterPlaceholder();
  @override
  void paint(Canvas canvas, Size size) =>
      fail('invalid size should be rejected');
  @override
  bool shouldRepaint(CustomPainter oldDelegate) => false;
}
