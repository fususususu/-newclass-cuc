import 'dart:convert';
import 'dart:io';

import 'package:campus_bridge/campus_bridge.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/features/tasks/task_images.dart';
import 'package:newclass/features/tasks/task_model.dart';
import 'package:newclass/features/tasks/task_store.dart';
import 'package:newclass/features/tasks/tasks.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

const _channel = MethodChannel('newclass/native');
const _name = '12345678-0000-4000-8000-000000000001.jpg';
const _course = Course(
  name: '物理',
  day: 1,
  sections: [1, 2],
  weeks: [1, 3],
  editId: 'physics',
);
ScheduleData _schedule(List<Course> courses, {String term = '2026-2027-1'}) =>
    ScheduleData(
      semester: term,
      timeModeId: '',
      weekdays: ScheduleData.weekdayNames,
      slots: ScheduleSlot.fallback,
      courses: courses,
      notes: const [],
      fetchedAt: DateTime(2026),
    );

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;
  late SharedPreferences prefs;
  late SettingsStore settings;
  late TaskStore store;
  late DateTime now;
  final published = <List<Map<String, dynamic>>>[];
  final due = DateTime(2026, 12, 31, 0, 10);

  setUp(() async {
    messenger.setMockMethodCallHandler(backgroundChannel, (call) async => true);
    addTearDown(
      () => messenger.setMockMethodCallHandler(backgroundChannel, null),
    );
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    settings = SettingsStore(prefs, FakeCredentialStore());
    await settings.load();
    await settings.saveSetup(
      account: ' test-student-a ',
      password: 'test-only',
      roomNo: '1001',
    );
    now = DateTime(2026, 12, 14);
    published.clear();
    store = TaskStore(
      settings,
      clock: () => now,
      publish: (items) async => published.add(items),
    );
  });
  tearDown(() => messenger.setMockMethodCallHandler(_channel, null));

  test(
    'all open items are projected, in order, without private fields',
    () async {
      final future = TaskItem(
        title: '  提交实验  ',
        note: '私有备注',
        course: TaskCourse.link(_schedule([_course]), _course),
        due: due,
        images: const [_name],
      );
      final earlier = TaskItem(title: '阅读', due: now);
      await Future.wait([
        store.save(store.session, future),
        store.save(store.session, earlier),
      ]);
      expect(published.last, [
        earlier.projection(),
        {
          'id': future.id,
          'title': '提交实验',
          'due': due.millisecondsSinceEpoch,
          'weekly': false,
        },
      ]);
      expect(prefs.getKeys().join(), isNot(contains(settings.account)));
      expect(
        prefs.getString(store.session.key),
        isNot(contains(settings.password)),
      );
      await store.toggle(store.session, earlier);
      expect(published.last, [future.projection()]);
      await store.sync();
      expect(store.items.first.note, '私有备注');
      expect(store.items.last.completedAt, now);
      await store.toggle(store.session, store.items.last);
      expect(published.last.first, earlier.projection());
      final rescheduled = TaskItem(
        id: future.id,
        title: '新截止时间',
        due: due.add(const Duration(days: 1)),
      );
      await store.save(store.session, rescheduled, original: future);
      expect(published.last.last, rescheduled.projection());
      await expectLater(store.delete(store.session, future), throwsStateError);
      await store.delete(store.session, rescheduled);
      expect(published.last, [earlier.projection()]);
    },
  );

  test('old task data retains its deadline and archive status', () {
    final archived = TaskItem(title: '旧作业', due: due, completedAt: now);
    final restored = TaskItem.fromJson({
      ...archived.toJson(),
      'minutesBefore': 30,
    });
    expect(restored.toJson(), archived.toJson());
    expect(restored.due, due);
    expect(restored.done, isTrue);
  });

  test('switch and switch back hide old items, clear native projection and reject stale editors', () async {
    final old = store.session;
    final task = TaskItem(title: '仅 A 可见', due: due);
    await store.save(old, task);
    await settings.updateAccount('test-student-b', password: 'sample-b');
    expect(store.items, isEmpty);
    await store.sync();
    expect(published.last, isEmpty);
    await store.save(store.session, TaskItem(title: '仅 B 可见', due: now));
    await settings.updateAccount('test-student-a', password: 'sample-a');
    await store.sync();
    expect(published[published.length - 2], isEmpty);
    expect(published.last, [task.projection()]);
    await expectLater(
      store.save(old, TaskItem(title: '过时的草稿', due: due)),
      throwsStateError,
    );
    settings.password = '';
    await store.sync();
    expect(store.items, isEmpty);
    expect(published.last, isEmpty);
    await expectLater(store.save(store.session, task), throwsStateError);
  });

  test('weekly rollover keeps native series ID, reopens once and rejects double completion', () async {
    final task = TaskItem(title: '周报', due: due, weekly: true);
    await store.save(store.session, task);
    await store.toggle(store.session, task);
    await expectLater(store.toggle(store.session, task), throwsStateError);
    final next = store.items.first;
    final archive = store.items.last;
    expect(next.id, task.id);
    expect(next.due, DateTime(2027, 1, 7, 0, 10));
    expect(archive.id, isNot(task.id));
    expect(archive.done, isTrue);
    expect(archive.weekly, isFalse);
    expect(published.last, [next.projection()]);
    await store.toggle(store.session, archive);
    expect(store.items.where((e) => e.weekly), hasLength(1));
    await store.toggle(store.session, store.items.first);
    expect(published.last, [next.projection()]);
    now = DateTime(2027, 1, 21, 0, 10);
    await store.sync();
    final before = jsonEncode(published.last);
    await store.sync();
    expect(jsonEncode(published.last), before);
    expect(published.last, hasLength(3));
    expect(
      published.last.where((e) => e['weekly'] == true).single['due'],
      now.millisecondsSinceEpoch,
    );
  });

  test('association survives local rename or move, expires on removal and term change', () {
    final parallel = _course.copyWith(editId: 'parallel', weeks: [2, 4]);
    final link = TaskCourse.link(_schedule([_course, parallel]), _course);
    final moved = _course.copyWith(day: 5, name: '大学物理', movedFromWeek: 1);
    expect(link.resolve(_schedule([parallel, moved])), same(moved));
    expect(link.resolve(_schedule([parallel])), isNull);
    expect(link.resolve(_schedule([_course], term: '2026-2027-2')), isNull);
    expect(link.resolve(null), isNull);
  });

  test('picker validates absolute paths, protects drafts, archives and other account copies', () async {
    final root = await Directory.systemTemp.createTemp('newclass-images');
    addTearDown(() => root.delete(recursive: true));
    final folder = await Directory.fromUri(root.uri.resolve('task_images/'))
        .create();
    final copy = await File.fromUri(folder.uri.resolve(_name))
        .writeAsBytes([1, 2]);
    final outside = await File.fromUri(root.uri.resolve(_name))
        .writeAsBytes([3]);
    final unrelated = await File.fromUri(
      folder.uri.resolve(_name.replaceFirst('.jpg', '.txt')),
    ).writeAsString('keep');
    expect(TaskImages.valid(_name.replaceFirst('.jpg', '.part')), isFalse);
    expect(TaskImages.valid('photo.jpg'), isFalse);
    final images = TaskImages(supportDirectory: root);
    final data = TaskStore(
      settings,
      attachments: images,
      publish: (_) async {},
      clock: () => now,
    );
    String? picked;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      expect(call.method, 'pickTaskImage');
      return picked;
    });
    expect(await images.pick(), isNull);
    picked = outside.path;
    await expectLater(images.pick(), throwsFormatException);
    expect(await images.read('../$_name'), isNull);
    picked = copy.path;
    expect(await images.pick(), _name);
    await data.sync();
    expect(await images.read(_name), [1, 2]);
    final task = TaskItem(
      title: '附图',
      due: due,
      weekly: true,
      images: const [_name],
    );
    await data.save(data.session, task);
    await data.discardDraft([_name]);
    await data.toggle(data.session, task);
    await data.delete(data.session, data.items.first);
    await settings.updateAccount('test-student-b', password: 'sample-b');
    await data.sync();
    expect(await copy.exists(), isTrue);
    await settings.updateAccount('test-student-a', password: 'sample-a');
    await data.sync();
    await data.delete(data.session, data.items.single);
    expect(await copy.exists(), isFalse);
    expect(await outside.exists(), isTrue);
    expect(await unrelated.exists(), isTrue);
    await copy.writeAsBytes([9]);
    await images.pick();
    await data.discardDraft([_name]);
    expect(await copy.exists(), isFalse);
  });

  test(
    'damaged task cache clears projection without overwriting data',
    () async {
      await prefs.setString(store.session.key, '{');
      await store.sync();
      expect(store.failed, isTrue);
      expect(published.last, isEmpty);
      expect(prefs.getString(store.session.key), '{');
    },
  );

  Widget app(Widget child, {double scale = 1}) => ChangeNotifierProvider.value(
    value: settings,
    child: MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: child,
    ),
  );

  testWidgets(
    'card hides future tasks, opens full list and handles complete and reopen',
    (tester) async {
      final data = TaskStore.of(settings);
      await data.save(data.session, TaskItem(title: '本日作业', due: now));
      await data.save(data.session, TaskItem(title: '未来的作业', due: due));
      await tester.pumpWidget(
        app(
          Scaffold(
            body: ListView(children: [TasksCard(now: now)]),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('本日作业'), findsOneWidget);
      expect(find.text('未来的作业'), findsNothing);
      await tester.tap(find.text('作业与待办'));
      await tester.pumpAndSettle();
      expect(find.text('未来的作业'), findsOneWidget);
      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('已归档'));
      await tester.pumpAndSettle();
      expect(find.text('本日作业'), findsOneWidget);
      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();
      expect(data.items.where((e) => e.done), isEmpty);
    },
  );

  testWidgets('editor validates title and saves weekly tasks', (tester) async {
    await tester.pumpWidget(app(const TasksPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加待办'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('请填写标题'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '周练');
    await tester.ensureVisible(find.text('每周重复'));
    await tester.tap(find.text('每周重复'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    final saved = TaskStore.of(settings).items.single;
    expect(saved.title, '周练');
    expect(saved.weekly, isTrue);
  });

  testWidgets(
    'expired link can be reassigned and removed without losing the task',
    (tester) async {
      final data = TaskStore.of(settings);
      final task = TaskItem(
        title: '实验报告',
        due: due,
        course: TaskCourse.link(_schedule([_course]), _course),
      );
      await data.save(data.session, task);
      final replacement = _course.copyWith(name: '实验课', editId: 'lab');
      settings.schedule = _schedule([replacement], term: '2026-2027-2');
      await tester.pumpWidget(app(const TasksPage()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('实验报告'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('关联已失效'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('实验课'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(data.items.single.course?.resolve(settings.schedule), replacement);
      expect(data.items.single.id, task.id);
      await tester.tap(find.text('实验报告'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('解除关联'));
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(data.items.single.course, isNull);
    },
  );

  testWidgets(
    'course editor supports narrow screen, invalidation and account switch privacy',
    (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      settings.schedule = _schedule([_course]);
      await tester.pumpWidget(
        app(
          Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => openCourseTask(context, _course),
                child: const Text('课程入口'),
              ),
            ),
          ),
          scale: 1.5,
        ),
      );
      await tester.tap(find.text('课程入口'));
      await tester.pumpAndSettle();
      expect(find.text('物理'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, '私人作业');
      await settings.saveSchedule(_schedule([]));
      await tester.pumpAndSettle();
      expect(find.textContaining('关联已失效'), findsOneWidget);
      await settings.updateAccount('test-student-b', password: 'sample-b');
      await syncTasks(settings);
      await tester.pumpAndSettle();
      expect(find.text('私人作业'), findsNothing);
      expect(find.text('账号已变化，请重新打开待办'), findsOneWidget);
    },
  );
}
