import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/features/schedule/schedule_export.dart';
import 'package:newclass/features/tasks/task_images.dart';
import 'package:newclass/features/wallpaper/wallpaper.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const wallpaper = MethodChannel('newclass/wallpaper');
  const native = MethodChannel('newclass/native');
  const files = TaskImages.filesChannel;
  tearDown(() {
    for (final channel in [wallpaper, native, files]) {
      messenger.setMockMethodCallHandler(channel, null);
    }
  });

  testWidgets('iOS opens the wallpaper picker and accepts cancellation', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsStore(
      await SharedPreferences.getInstance(),
      FakeCredentialStore(),
    );
    addTearDown(settings.dispose);
    final calls = <String>[];
    messenger.setMockMethodCallHandler(wallpaper, (call) async {
      calls.add(call.method);
      return null;
    });
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: settings,
        child: const MaterialApp(home: WallpaperPage()),
      ),
    );
    await tester.ensureVisible(find.text('选择图片'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('选择图片'));
    await tester.pumpAndSettle();
    expect(calls, ['pick']);
    expect(find.text('更换图片'), findsNothing);
    expect(find.textContaining('仅在 Android'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  test(
    'image picker and shared files require app-private UUID paths',
    () async {
      final root = await Directory.systemTemp.createTemp('newclass-ios-files');
      addTearDown(() => root.delete(recursive: true));
      final folder = await Directory.fromUri(root.uri.resolve('task_images/'))
          .create();
      const name = '3ae89a78-dff0-4fa2-a160-bb3323917052.heic';
      final photo = await File.fromUri(folder.uri.resolve(name))
          .writeAsBytes([1]);
      final outside = await File.fromUri(root.uri.resolve(name))
          .writeAsBytes([2]);
      final images = TaskImages(supportDirectory: root);
      messenger.setMockMethodCallHandler(native, (call) async {
        expect(call.method, 'pickTaskImage');
        return photo.path;
      });
      expect(await images.pick(), name);
      var shared = outside.path;
      messenger.setMockMethodCallHandler(files, (call) async {
        expect(call.method, 'takeShare');
        return {
          'text': ' 实验 ',
          'files': [shared],
          'skipped': true,
        };
      });
      await expectLater(images.takeShare(), throwsFormatException);
      shared = photo.path;
      final draft = (await images.takeShare())!;
      expect(draft.files, [name]);
      expect(draft.text, '实验');
      expect(draft.skipped, isTrue);
      await images.clean({});
      expect(await photo.exists(), isTrue);
      images.release(draft.files);
      await images.clean({});
      expect(await photo.exists(), isFalse);
      expect(await outside.exists(), isTrue);
    },
  );

  test(
    'document export forwards the file name and treats cancellation as false',
    () async {
      final bytes = Uint8List.fromList(
        'BEGIN:VCALENDAR\r\nEND:VCALENDAR\r\n'.codeUnits,
      );
      messenger.setMockMethodCallHandler(native, (call) async {
        expect(call.method, 'saveExport');
        expect(call.arguments, {'name': '学期课表.ics', 'bytes': bytes});
        return false;
      });
      expect(await saveScheduleExport('学期课表.ics', bytes), isFalse);
    },
  );
}
