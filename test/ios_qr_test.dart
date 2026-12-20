import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/features/backup/backup.dart';
import 'package:newclass/features/backup/backup_data.dart';
import 'package:newclass/features/backup/backup_service.dart';
import 'package:newclass/features/friends/friend_plan.dart';
import 'package:newclass/features/friends/friend_share.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

final _android = {
  'widgets': {
    'palette': 'system',
    'opacity': 90,
    'tomorrow': true,
    'font': 100,
    'radius': 12,
    'mode': 'card',
    'weather': false,
    'tasks': true,
    'trend': false,
  },
  'updates': {'automatic': false, 'route': ''},
  'reminders': {'course': true, 'live': true},
  'cat': {'nickname': '小橘', 'enabled': true},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const backup = MethodChannel('newclass/backup');
  const friends = MethodChannel('newclass/friends');
  const widgets = MethodChannel('home_widget');
  late SharedPreferences prefs;
  late SettingsStore store;
  late List<MethodCall> widgetCalls;
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);

  setUp(() async {
    SharedPreferences.setMockInitialValues({'update.automatic': true});
    prefs = await SharedPreferences.getInstance();
    store = SettingsStore(prefs, FakeCredentialStore())..account = 'sample';
    widgetCalls = [];
    messenger.setMockMethodCallHandler(widgets, (call) async {
      widgetCalls.add(call);
      throw PlatformException(code: 'no-app-group');
    });
  });
  tearDown(() {
    for (final channel in [backup, friends, widgets]) {
      messenger.setMockMethodCallHandler(channel, null);
    }
    store.dispose();
  });

  testWidgets(
    'iOS captures defaults without HomeWidget and skips legacy Android settings',
    (tester) async {
      expect(supportsSettingsCode, isTrue);
      final service = BackupService(store);
      final captured = await service.capture(
        BackupItem.values.toSet(),
        includeCredentials: false,
      );
      expect(
        captured.items,
        unorderedEquals([
          BackupItem.appearance,
          BackupItem.preferences,
          BackupItem.cat,
        ]),
      );
      expect(captured.settings.containsKey('reminders'), isFalse);
      final decoded = BackupData.decode(
        jsonEncode({'version': 1, 'items': _android}),
        encrypted: false,
      );
      expect(
        decoded.items,
        containsAll([BackupItem.updates, BackupItem.widgets]),
      );
      await service.apply(decoded, decoded.items);
      expect(widgetCalls, isEmpty);
      expect(decoded.settings.containsKey('reminders'), isFalse);
      expect(prefs.getBool('update.automatic'), isTrue);
      expect(prefs.containsKey('update.route'), isFalse);
    },
    variant: ios,
  );

  testWidgets(
    'iOS preview excludes Android-only settings before confirmation',
    (tester) async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(backup, (call) async {
        calls.add(call.method);
        if (call.method == 'image') return 'NCS1:fixture';
        return jsonEncode({'version': 1, 'items': _android});
      });
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: store,
          child: const MaterialApp(home: BackupPage()),
        ),
      );
      await tester.tap(find.text('从图片恢复'));
      await tester.pumpAndSettle();
      expect(calls, ['image', 'decode']);
      expect(find.textContaining('已跳过'), findsOneWidget);
      expect(find.text(BackupItem.updates.label), findsNothing);
      expect(find.text(BackupItem.widgets.label), findsNothing);
      await tester.tap(find.text('确认恢复'));
      await tester.pumpAndSettle();
      expect(find.text('个人设置已恢复'), findsOneWidget);
      expect(widgetCalls, isEmpty);
    },
    variant: ios,
  );

  testWidgets('iOS friend file import accepts the Android schedule fixture', (
    tester,
  ) async {
    const document =
        '["newclass-friends-1","2026-09-07",7,[[0,1,2,480,570,"数学","",""]],"5f8ea8ca5be373e4347115a1f97b9d646b4bc3dcad06dcadffb9b5093639c762"]';
    messenger.setMockMethodCallHandler(
      friends,
      (call) async => call.method == 'file' ? document : null,
    );
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: Text('import'))),
    );
    final picked = pickFriend(tester.element(find.text('import')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('从文件导入'));
    await tester.pumpAndSettle();
    expect(FriendPlan.decode((await picked)!).meetings.single.title, '数学');
  }, variant: ios);
}
