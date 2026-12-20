import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:campus_bridge/campus_bridge.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/features/schedule/cat_profile.dart';
import 'package:newclass/features/tasks/task_images.dart';
import 'package:newclass/features/tasks/task_model.dart';
import 'package:newclass/features/tasks/task_store.dart';
import 'package:newclass/features/tasks/tasks.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

const _base = 'a1234567-1234-4567-88ab-000000000001';
const _image = '$_base.png';
const _document = '$_base.docx';
const _channel = TaskImages.filesChannel;

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late SettingsStore settings;
  late SharedPreferences prefs;
  late TaskStore store;
  final now = DateTime(2026, 12, 31, 9);

  setUp(() async {
    messenger.setMockMethodCallHandler(backgroundChannel, (_) async => true);
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    settings = SettingsStore(prefs, FakeCredentialStore());
    await settings.load();
    await settings.saveSetup(
      account: 'tasks-a',
      password: 'test-only',
      roomNo: '101',
    );
    store = TaskStore(settings, clock: () => now, publish: (_) async {});
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(backgroundChannel, null);
    messenger.setMockMethodCallHandler(_channel, null);
  });

  test('v1 data remains readable, new fields stay private and malformed inputs fail', () async {
    final old = TaskItem(title: '历史记录', due: now).toJson()
      ..remove('priority')
      ..remove('subtasks')
      ..remove('documents');
    await prefs.setString(store.session.key, jsonEncode([old]));
    await store.sync();
    final task = store.items.single;
    expect(task.priority, TaskPriority.normal);
    expect(task.subtasks, isEmpty);
    expect(task.documents, isEmpty);
    expect(() => TaskSubtask('  '), throwsFormatException);
    expect(
      () => TaskItem.fromJson({...old, 'priority': 'other'}),
      throwsArgumentError,
    );
    for (final invalid in [
      '../$_document',
      '$_base.pdf.exe',
      '$_base.DOC',
      _image,
    ]) {
      expect(TaskImages.validDocument(invalid), isFalse);
      await expectLater(
        store.save(
          store.session,
          TaskItem(title: '文档', due: now, documents: [invalid]),
        ),
        throwsStateError,
      );
    }
    for (final ext in ['doc', 'docx', 'pdf']) {
      expect(TaskImages.validDocument('$_base.$ext'), isTrue);
      expect(TaskImages.valid('$_base.$ext'), isFalse);
    }
  });

  test('postpone preserves progress and series, resets only next week and rewards archive once', () async {
    final task = TaskItem(
      title: '周报',
      due: now,
      weekly: true,
      priority: TaskPriority.high,
      subtasks: [TaskSubtask('初稿', done: true), TaskSubtask('校对')],
      documents: const [_document],
      images: const [_image],
    );
    await store.save(store.session, task);
    final due = DateTime(2027, 1, 1, 10);
    await store.postpone(store.session, task, due);
    await store.sync();
    final moved = store.items.single;
    expect(moved.id, task.id);
    expect(moved.completedSteps, 1);
    expect(moved.projection().keys, ['id', 'title', 'due', 'weekly']);
    expect(() => moved.postponed(now), throwsStateError);
    await expectLater(
      store.postpone(store.session, task, due),
      throwsStateError,
    );
    final key = catProfileKey(settings.account);
    int rewards() =>
        CatProfile.fromJson(jsonDecode(prefs.getString(key)!)).fish;
    expect(prefs.containsKey(key), isFalse);
    await store.toggle(store.session, moved);
    final next = store.items.first;
    final archived = store.items.last;
    expect(archived.completedSteps, 1);
    expect(archived.id, isNot(next.id));
    expect(() => archived.postponed(DateTime(2028)), throwsStateError);
    expect(next.due, DateTime(2027, 1, 8, 10));
    expect(next.priority, TaskPriority.high);
    expect(next.completedSteps, 0);
    expect(next.subtasks.map((s) => s.title), ['初稿', '校对']);
    expect(next.attachments, [_image, _document]);
    expect(rewards(), 1);
    await store.toggle(store.session, archived);
    await store.toggle(store.session, store.items.first);
    expect(rewards(), 1);
    await store.toggle(store.session, next);
    expect(rewards(), 2);
    await prefs.setString(key, '{');
    await store.toggle(store.session, store.items.first);
    expect(store.items.where((item) => item.done), hasLength(3));
    expect(prefs.getString(key), '{');
  });

  test('weekly stats use local Monday boundaries and distinguish due from completed', () {
    final start = DateTime(2026, 12, 28);
    final end = DateTime(2027, 1, 4);
    final stats = TaskWeekStats([
      TaskItem(title: '已逾期', due: start),
      TaskItem(title: '下周截止本周完成', due: end, completedAt: start),
      TaskItem(
        title: '本周截止上周完成',
        due: now,
        completedAt: DateTime(2026, 12, 27),
      ),
      TaskItem(title: '下周截止', due: end),
      TaskItem(title: '周末', due: end.subtract(const Duration(minutes: 1))),
      TaskItem(title: '今天完成', due: now, completedAt: now),
    ], now);
    expect(stats.start, start);
    expect(
      [stats.due, stats.finished, stats.completed, stats.overdue],
      [4, 2, 2, 1],
    );
  });

  test('private copies from picker and mixed share survive cleanup only while referenced', () async {
    final root = await Directory.systemTemp.createTemp('newclass-attachments');
    addTearDown(() => root.delete(recursive: true));
    final folder = await Directory.fromUri(root.uri.resolve('task_images/'))
        .create();
    final doc = await File.fromUri(folder.uri.resolve(_document))
        .writeAsBytes([1]);
    final image = await File.fromUri(folder.uri.resolve(_image))
        .writeAsBytes([2]);
    final outside = await File.fromUri(root.uri.resolve(_document))
        .writeAsBytes([3]);
    final files = TaskImages(supportDirectory: root);
    final data = TaskStore(
      settings,
      attachments: files,
      clock: () => now,
      publish: (_) async {},
    );
    final reply = Completer<Map<String, dynamic>>();
    var picked = outside.path;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      switch (call.method) {
        case 'takeShare':
          return reply.future;
        case 'pickDocument':
          return picked;
        case 'openDocument':
          expect(call.arguments, _document);
          return true;
        default:
          fail(call.method);
      }
    });
    await expectLater(files.pick(document: true), throwsFormatException);
    picked = image.path;
    await expectLater(files.pick(document: true), throwsFormatException);
    picked = doc.path;
    expect(await files.pick(document: true), _document);
    expect(await files.openDocument('../$_document'), isFalse);
    expect(await files.openDocument(_image), isFalse);
    expect(await files.openDocument(_document), isTrue);
    final pending = files.takeShare();
    await data.sync();
    expect(await image.exists(), isTrue);
    reply.complete({
      'subject': '作业',
      'text': '要求',
      'files': [doc.path, image.path],
      'skipped': true,
    });
    final share = (await pending)!;
    expect(share.files, [_document, _image]);
    expect(share.skipped, isTrue);
    await data.sync();
    expect(await files.read(_document), [1]);
    final task = TaskItem(
      title: '私有文档',
      documents: const [_document],
      due: now,
    );
    await data.save(data.session, task);
    await data.discardDraft(share.files);
    expect(await image.exists(), isFalse);
    await data.toggle(data.session, task);
    await settings.updateAccount('tasks-b', password: 'sample-b');
    await data.sync();
    expect(await doc.exists(), isTrue);
    await settings.updateAccount('tasks-a', password: 'sample-a');
    await data.sync();
    await data.delete(data.session, data.items.single);
    expect(await doc.exists(), isFalse);
    expect(await files.openDocument(_document), isFalse);
    expect(await outside.exists(), isTrue);
  });

  Widget app({
    GlobalKey<NavigatorState>? key,
    Widget home = const TasksPage(),
  }) => ChangeNotifierProvider.value(
    value: settings,
    child: MaterialApp(navigatorKey: key, home: home),
  );

  testWidgets(
    'calendar, course filter, statistics and postponement agree across tabs',
    (tester) async {
      final data = TaskStore.of(settings);
      final day = DateUtils.dateOnly(DateTime.now());
      final due = DateTime(day.year, day.month, day.day, 23, 59);
      await data.save(
        data.session,
        TaskItem(
          title: '阅读',
          due: due,
          course: const TaskCourse('2026', 'a', '物理'),
        ),
      );
      await data.save(
        data.session,
        TaskItem(title: '整理', due: due, priority: TaskPriority.high),
      );
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await tester.tap(find.text('优先级'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('整理')).dy,
        lessThan(tester.getTopLeft(find.text('阅读')).dy),
      );
      await tester.tap(find.byTooltip('筛选课程'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('未关联课程'));
      await tester.pumpAndSettle();
      expect(find.text('阅读'), findsNothing);
      await tester.tap(find.byTooltip('本周统计'));
      await tester.pumpAndSettle();
      expect(find.text('本周截止 1 项，已完成 0 项'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('日历'));
      await tester.pumpAndSettle();
      expect(find.textContaining('日截止 · 1 项'), findsOneWidget);
      await tester.tap(find.byTooltip('下个月'));
      await tester.pumpAndSettle();
      expect(find.text('当天没有截止事项'), findsOneWidget);
      await tester.tap(find.text('今天'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('延期 1 天'));
      await tester.pumpAndSettle();
      expect(
        data.items.last.due,
        DateTime(day.year, day.month, day.day + 1, 23, 59),
      );
      expect(find.text('当天没有截止事项'), findsOneWidget);
    },
  );

  testWidgets(
    'search opens current task details, priority and subtask edits persist',
    (tester) async {
      final data = TaskStore.of(settings);
      final task = TaskItem(title: '实验', due: now);
      await data.save(data.session, task);
      final key = GlobalKey<NavigatorState>();
      await tester.pumpWidget(app(key: key));
      await tester.pumpAndSettle();
      unawaited(openTaskDetail(key.currentState!.overlay!.context, task.id));
      await tester.pumpAndSettle();
      expect(find.text('编辑待办'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byTooltip('添加子任务'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('高'));
      await tester.tap(find.byTooltip('添加子任务'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), '检查单位');
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('检查单位'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Checkbox));
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(data.items.single.priority, TaskPriority.high);
      expect(data.items.single.completedSteps, 1);
      await data.delete(data.session, data.items.single);
      await openTaskDetail(key.currentState!.overlay!.context, task.id);
      await tester.pumpAndSettle();
      expect(find.text('待办已不存在'), findsOneWidget);
    },
  );

  testWidgets('narrow calendar creates on selected date with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      app(
        home: const MediaQuery(
          data: MediaQueryData(
            size: Size(320, 740),
            textScaler: TextScaler.linear(1.5),
          ),
          child: TasksPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('日历'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('7'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('在选中日期添加待办'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('在选中日期添加待办'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '指定日期');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(TaskStore.of(settings).items.single.due.day, 7);
  });

  testWidgets('incoming data cannot cross account changes during copy', (
    tester,
  ) async {
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(app(key: key, home: const Scaffold()));
    final receiver = TaskShareReceiver();
    addTearDown(receiver.dispose);
    final copying = Completer<Map<String, dynamic>>();
    messenger.setMockMethodCallHandler(
      _channel,
      (call) async => copying.isCompleted ? null : copying.future,
    );
    receiver.start(key, settings);
    await tester.pump();
    await settings.updateAccount('tasks-b', password: 'sample-b');
    copying.complete({'text': '上个账号的分享', 'files': []});
    await tester.pumpAndSettle();
    expect(find.text('分享草稿'), findsNothing);
    expect(receiver.busy, isFalse);
    expect(TaskStore.of(settings).items, isEmpty);
  });

  testWidgets(
    'cold start pulls once, incoming shares queue drafts until save or dismissal',
    (tester) async {
      final key = GlobalKey<NavigatorState>();
      await tester.pumpWidget(app(key: key, home: const Scaffold()));
      final receiver = TaskShareReceiver();
      addTearDown(receiver.dispose);
      final queue = <Map<String, dynamic>>[
        {'text': '第一行\n第二行', 'files': []},
      ];
      messenger.setMockMethodCallHandler(_channel, (call) async {
        expectSync(call.method, 'takeShare');
        return queue.isEmpty ? null : queue.removeAt(0);
      });
      Future<void> notify() async {
        await messenger.handlePlatformMessage(
          _channel.name,
          _channel.codec.encodeMethodCall(const MethodCall('shareReady')),
          (_) {},
        );
        await tester.pumpAndSettle();
      }

      receiver.start(key, settings);
      await tester.pumpAndSettle();
      expect(receiver.busy, isTrue);
      expect(find.text('分享草稿'), findsOneWidget);
      expect(find.text('第一行'), findsOneWidget);
      final data = TaskStore.of(settings);
      expect(data.items, isEmpty);
      queue.add({'subject': '热启动', 'text': '附加说明', 'files': []});
      await notify();
      expect(find.text('热启动'), findsNothing);
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(data.items.single.note, '第一行\n第二行');
      expect(queue, isEmpty);
      expect(receiver.busy, isTrue);
      expect(find.text('分享草稿'), findsOneWidget);
      expect(find.text('热启动'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(receiver.busy, isFalse);
      expect(data.items, hasLength(1));
      queue.add({'text': '新分享', 'files': []});
      await notify();
      expect(find.text('分享草稿'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await notify();
      expect(find.text('分享草稿'), findsNothing);
    },
  );
}
