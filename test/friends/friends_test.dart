import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/features/friends/friend_plan.dart';
import 'package:newclass/features/friends/friend_store.dart';
import 'package:newclass/features/friends/friends.dart';
import 'package:campus_bridge/campus_bridge.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../fakes.dart';

final monday = DateTime(2026, 9, 7);
const lesson = Course(
  name: '合成课程',
  teacher: '教师甲',
  room: '教室乙',
  note: '私人笔记',
  editId: 'local-id',
  rawWeeks: '私密原始周次',
  rawPeriod: '其他字段',
  day: 1,
  sections: [1, 2],
  weeks: [1, 3],
  timeRange: '08:00-09:40',
);
ScheduleData schedule(List<Course> courses) => ScheduleData(
  semester: 'synthetic',
  timeModeId: 'private-id',
  weekdays: ScheduleData.weekdayNames,
  slots: ScheduleSlot.fallback,
  courses: courses,
  notes: const ['总备注'],
  fetchedAt: monday,
  weekCount: 4,
);
FriendPlan plan(List<Course> courses, {DateTime? start}) =>
    FriendPlan.fromSchedule(schedule(courses), start ?? monday);
final sample = plan([lesson]).encode();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'copies whitelist fields and respect each privacy switch independently',
    () {
      final data = schedule([lesson]);
      for (var flags = 0; flags < 8; flags++) {
        final privacy = FriendPrivacy(
          title: flags.isOdd,
          room: flags & 2 != 0,
          teacher: flags & 4 != 0,
        );
        final doc = FriendPlan.fromSchedule(
          data,
          monday,
          privacy: privacy,
        ).encode();
        final copy = FriendPlan.decode(doc);
        expect(copy.meetings.length, 2);
        expect(doc.contains('合成课程'), privacy.title);
        expect(doc.contains('教室乙'), privacy.room);
        expect(doc.contains('教师甲'), privacy.teacher);
        for (final hidden in [
          '私人笔记',
          'local-id',
          '私密原始周次',
          '其他字段',
          'private-id',
          '总备注',
          'synthetic',
        ]) {
          expect(doc, isNot(contains(hidden)));
        }
        expect(copy.encode(), doc);
        expect(copy.on(monday).single.time, (start: 480, end: 580));
      }
    },
  );

  test('real dates match opposite teaching-week parity and merge overlapping intervals', () {
    final a = plan([lesson]);
    final b = plan([
      lesson.copyWith(weeks: [2, 4], timeRange: '09:00-10:00'),
      lesson.copyWith(weeks: [2], timeRange: '10:00-11:00', name: '相邻'),
      lesson.copyWith(weeks: [2], timeRange: '11:15-12:00', name: '短间隔'),
    ], start: dayPlus(monday, -7));
    expect(
      commonFree(
        [a, b],
        DateTime(2026, 9, 7, 23, 59),
        from: 420,
        until: 780,
      ).windows,
      [(start: 420, end: 480), (start: 720, end: 780)],
    );
    expect(
      commonFree([a, b], dayPlus(monday, 7), from: 480, until: 720).windows,
      [(start: 480, end: 720)],
    );
    expect(
      commonFree([a, b], dayPlus(monday, 14), from: 540, until: 720).windows,
      [(start: 600, end: 720)],
    );
    expect(
      commonFree([a, b], dayPlus(monday, 21)).status,
      FreeStatus.outsideTerm,
    );
    expect(
      commonFree([a, b], dayPlus(monday, -1)).status,
      FreeStatus.outsideTerm,
    );
    expect(commonFree([], monday).status, FreeStatus.noParticipants);
    expect(
      () => commonFree([a], monday, from: 720, until: 480),
      throwsArgumentError,
    );
  });

  test('cancellations are dropped, rescheduled lessons and recurring weekend survive year boundary', () {
    final start = DateTime(2026, 12, 28);
    final p = plan([
      lesson.copyWith(flag: '停课'),
      lesson.copyWith(name: '合成课程（停课）'),
      lesson.copyWith(room: '停课'),
      lesson.copyWith(day: 5, weeks: [1], flag: 'P', movedFromWeek: 2),
      lesson.copyWith(day: 7, weeks: []),
    ], start: start);
    expect(p.on(start), isEmpty);
    expect(p.on(DateTime(2027, 1, 1)), hasLength(1));
    expect(p.on(DateTime(2027, 1, 10)), hasLength(1));
    expect(p.on(DateTime(2027, 1, 11)), isEmpty);
    expect(p.meetings, hasLength(5));
  });

  test(
    'partial official term and unknown times cannot create false free days',
    () {
      final p = FriendPlan.fromSchedule(
        schedule([
          lesson.copyWith(day: 7, weeks: []),
          lesson.copyWith(day: 1, weeks: [], timeRange: ''),
          lesson.copyWith(day: 2, weeks: [1], sections: [], timeRange: ''),
        ]),
        monday,
        official: (start: monday, end: dayPlus(monday, 9), weeks: 2),
      );
      expect(p.days, 10);
      expect(p.meetings, hasLength(4));
      expect(commonFree([p], monday).status, FreeStatus.unknownTime);
      expect(commonFree([p], dayPlus(monday, 1)).windows, isEmpty);
      expect(
        commonFree([p], dayPlus(monday, 10)).status,
        FreeStatus.outsideTerm,
      );
      expect(commonFree([p], dayPlus(monday, 9)).windows, [
        (start: 480, end: 1320),
      ]);
    },
  );

  test('reject malformed, corrupted, unsupported and oversized documents and invalid backup entries', () {
    for (final input in [
      '',
      'https://example.invalid/',
      '{}',
      '[',
      sample.replaceAll('课程', '改动'),
      sample.replaceFirst('friends-1', 'friends-2'),
      sample.replaceFirst('480', '-8'),
      sample.replaceFirst('2026-09-07', '2026-09-08'),
      '0' * (FriendPlan.maxBytes + 1),
    ]) {
      expect(() => FriendPlan.decode(input), throwsFormatException);
    }
    final e = FriendCopy('小星', friendColors[1], sample);
    expect(FriendStore.decode(jsonEncode([e])).single.toJson(), e.toJson());
    for (final raw in [
      jsonEncode([e, e]),
      jsonEncode([
        {...e.toJson(), 'private': 'hidden'},
      ]),
      '{}',
      '[null]',
    ]) {
      expect(() => FriendStore.decode(raw), throwsFormatException);
    }
  });

  group('account and page', () {
    const channel = MethodChannel('newclass/friends');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late SharedPreferences prefs;
    late SettingsStore settings;
    late List<MethodCall> calls;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      settings = SettingsStore(prefs, FakeCredentialStore())
        ..account = 'synthetic-A'
        ..password = 'password-test'
        ..schedule = schedule([lesson])
        ..semesterStart = monday;
      calls = [];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return switch (call.method) {
          'image' || 'scan' || 'file' => sample,
          'saveFile' || 'saveImage' => true,
          _ => null,
        };
      });
    });
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('account isolation, backup round-trip, stale edits and damaged record preservation', () async {
      final a = FriendStore(settings), stale = FriendStore(settings);
      expect(a.key, FriendStore.keyFor(' synthetic-A '));
      expect(a.key, isNot(contains(settings.account)));
      expect(await a.load(), isEmpty);
      await stale.load();
      final e = FriendCopy('小星', friendColors[2], sample);
      await a.save([e]);
      final backup = prefs.getString(a.key)!;
      expect(backup, isNot(contains(settings.password)));
      expect(FriendStore.decode(backup).single.toJson(), e.toJson());
      await expectLater(stale.save([]), throwsStateError);
      settings.account = 'synthetic-B';
      expect(await FriendStore(settings).load(), isEmpty);
      await expectLater(a.save([]), throwsStateError);
      expect(prefs.getString(a.key), backup);
      settings.account = 'synthetic-A';
      await prefs.setString(a.key, 'corrupted');
      final damaged = FriendStore(settings);
      await expectLater(damaged.load(), throwsFormatException);
      await expectLater(damaged.save([]), throwsStateError);
      expect(prefs.getString(a.key), 'corrupted');
    });

    test('load 不被挂起的缓存锁堵住（好友页永久转圈回归）', () async {
      // 占住全局缓存锁不释放：旧 load 无 waitTimeout 会无界排队。
      final hold = Completer<void>();
      unawaited(withCacheLock(() => hold.future));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final items = await FriendStore(settings)
          .load()
          .timeout(const Duration(seconds: 5));
      expect(items, isEmpty);
      hold.complete();
    });

    Future<void> show(WidgetTester tester) async {
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: settings,
          child: const MaterialApp(home: FriendsPage()),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> tap(WidgetTester tester, String label) async {
      if (find.text(label).last.hitTestable().evaluate().isEmpty) {
        await tester.ensureVisible(find.text(label).last);
      }
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    testWidgets(
      'image import preview, overlay, free time, edit, delete and file update',
      (tester) async {
        await show(tester);
        await tap(tester, '添加好友');
        await tap(tester, '从图片识别二维码');
        expect(calls.single.method, 'image');
        expect(await FriendStore(settings).load(), isEmpty);
        await tester.enterText(find.byType(TextFormField), '小星');
        await tap(tester, '确认导入');
        expect(find.text('小星 · 合成课程'), findsOneWidget);
        expect(find.text('我 · 合成课程'), findsOneWidget);
        await tap(tester, '共同空闲');
        expect(find.text('09:40–22:00'), findsOneWidget);
        await tap(tester, '我');
        expect(find.textContaining('所选 1 人'), findsOneWidget);
        Future<void> menu(String name, String action) async {
          await tester.tap(find.byTooltip('管理$name'));
          await tester.pumpAndSettle();
          await tap(tester, action);
        }

        await menu('小星', '修改备注与颜色');
        await tester.enterText(find.byType(TextFormField), '同桌');
        await tester.tap(find.byTooltip('颜色 3'));
        await tap(tester, '保存');
        final saved = (await FriendStore(settings).load()).single;
        expect(saved.name, '同桌');
        expect(saved.color, friendColors[2]);
        await menu('同桌', '更新课表副本');
        await tap(tester, '从文件导入');
        await tap(tester, '确认导入');
        expect(calls.last.method, 'file');
        expect(await FriendStore(settings).load(), hasLength(1));
        await menu('同桌', '删除好友课表');
        await tap(tester, '删除');
        expect(await FriendStore(settings).load(), isEmpty);
        expect(settings.schedule!.courses.single, lesson);
      },
    );

    testWidgets(
      'scan confirmation and saving a generated code on a narrow phone',
      (tester) async {
        tester.view.physicalSize = const Size(340, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final png = base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
        );
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return switch (call.method) {
            'scan' => sample,
            'qr' => png,
            'saveImage' => true,
            _ => null,
          };
        });
        await show(tester);
        await tap(tester, '添加好友');
        await tap(tester, '扫码导入');
        expect(calls.single.method, 'scan');
        await tap(tester, '取消');
        expect(await FriendStore(settings).load(), isEmpty);
        await tap(tester, '分享我的课表');
        await tap(tester, '课程名称');
        await tap(tester, '生成二维码');
        expect(calls.last.arguments['document'], isNot(contains('合成课程')));
        await tap(tester, '保存二维码图片');
        expect(calls.last.arguments['bytes'], png);
        await tester.drag(find.byType(ListView).last, const Offset(0, 580));
        await tester.pumpAndSettle();
        await tap(tester, '教室');
        expect(find.text('保存二维码图片'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('QR overflow offers same privacy-filtered document as file', (
      tester,
    ) async {
      await show(tester);
      await tap(tester, '分享我的课表');
      await tap(tester, '教师');
      await tap(tester, '生成二维码');
      expect(find.textContaining('超出二维码容量'), findsOneWidget);
      final raw = calls.single.arguments['document'] as String;
      expect(raw, contains('教师甲'));
      expect(raw, isNot(contains('教室乙')));
      expect(raw, isNot(contains('私人笔记')));
      await tap(tester, '导出课表文件');
      expect(utf8.decode(calls.last.arguments['bytes'] as Uint8List), raw);
      expect(find.text('好友课表文件已保存'), findsOneWidget);
    });

    testWidgets(
      'camera cancellation and corrupt import leave storage untouched',
      (tester) async {
        messenger.setMockMethodCallHandler(
          channel,
          (call) async => call.method == 'scan' ? null : 'broken',
        );
        await show(tester);
        await tap(tester, '添加好友');
        await tap(tester, '扫码导入');
        expect(find.byType(TextFormField), findsNothing);
        await tap(tester, '添加好友');
        await tap(tester, '从文件导入');
        expect(find.textContaining('损坏'), findsOneWidget);
        expect(await FriendStore(settings).load(), isEmpty);
      },
    );
  });
}
