import 'dart:ui' as ui;

import 'package:campus_bridge/campus_bridge.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/electricity_balance.dart';
import 'package:newclass/core/models/electricity_history.dart';
import 'package:newclass/core/models/room_ref.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/schedule/schedule_edits.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/features/report/report_data.dart';
import 'package:newclass/features/report/report_poster.dart';
import 'package:newclass/features/report/semester_report.dart';
import 'package:newclass/features/tasks/task_model.dart';
import 'package:newclass/features/tasks/task_store.dart';
import 'package:newclass/theme/app_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

final _start = DateTime(2026, 9, 7);
DateTime _at(int hour) => _start.add(Duration(hours: hour));
const _term = '2026-2027-1';
const _course = Course(
  name: '微积分私课',
  teacher: '隐私教师',
  room: '隐私教室',
  note: '隐私备注',
  day: 1,
  weeks: [1, 2],
  sections: [1, 2],
);
const _slots = [
  ScheduleSlot(label: '1', sections: [1, 2], timeRange: '08:00-09:30'),
  ScheduleSlot(label: '2', sections: [3, 4], timeRange: '10:00-11:30'),
];
ScheduleData _table(
  List<Course> courses, {
  int weeks = 2,
  String term = _term,
  List<ScheduleSlot> slots = _slots,
}) => ScheduleData(
  semester: term,
  timeModeId: '',
  weekdays: ScheduleData.weekdayNames,
  slots: slots,
  courses: courses,
  notes: const ['隐私课表说明'],
  fetchedAt: _start,
  weekCount: weeks,
);
SemesterReportData _report(
  ScheduleData table, {
  DateTime? now,
  bool names = false,
}) => SemesterReportData(
  schedule: table,
  semesterStart: _start,
  now: now ?? _at(10),
  showCourseNames: names,
);

const _room = RoomRef(
  roomNo: '1001',
  sysid: 's',
  areaid: 'a',
  districtid: 'd',
  buildid: 'b',
  floorid: 'f',
  roomid: 'r',
  roomName: '隐私宿舍',
  buildName: '隐私楼',
  floorName: '1层',
);
ElectricityHistory _readings(Map<int, num> samples) => samples.entries.fold(
  const ElectricityHistory(),
  (history, e) => history.record(
    ElectricityBalance(
      degree: '${e.value}',
      fetchedAt: _at(e.key),
      room: _room,
    ),
  ),
);

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  group('学期回顾 · 课程', () {
    test('去重合并连堂、排除间隔与停课、按教师分科，未下课不计已结束', () {
      final table = _table([
        _course,
        _course,
        _course.copyWith(sections: [3, 4], weeks: [1]),
        _course.copyWith(teacher: '另一个人', day: 2, weeks: [1], flag: 'P'),
        _course.copyWith(name: '物理（停课）'),
        _course.copyWith(room: '停课'),
      ]);
      final s = _report(table);
      expect(s.total.sessions, 3);
      expect(s.total.sections, 8);
      expect(s.total.minutes, 360);
      expect(s.total.finished, 0);
      expect(s.timed, 3);
      expect(s.classDays, 3);
      expect(s.subjects, 2);
      expect(s.weeks, [2, 1]);
      expect(s.leaders.map((r) => r.name), [null, null]);
      expect(s.leaders.first.sessions, 2);
      final later = _report(
        table,
        now: DateTime(2026, 9, 7, 11, 30),
        names: true,
      );
      expect(later.total.finished, 1);
      expect(later.leaders.first.name, _course.name);
    });

    test('连堂缺尾段保留课次与早课，不推算时长，不提前判断结束', () {
      final s = _report(
        _table(
          [
            _course.copyWith(
              sections: [1, 2, 3, 4],
              weeks: [1],
              timeRange: '08:00-09:30',
            ),
            _course.copyWith(day: 3, weeks: [1]),
          ],
          slots: [_slots.first, ScheduleSlot.fallback[1]],
        ),
      );
      expect(s.timed, 1);
      expect(s.total.minutes, 90);
      expect(s.total.unknownDuration, 1);
      expect(s.unknownToday, 1);
      expect(s.early, 2);
      expect(s.total.finished, 0);
    });

    test('整学期早八与晚课边界、最后一周及自定义开学日', () {
      final table = _table([
        _course.copyWith(timeRange: '08:59-10:00', weeks: []),
        _course.copyWith(timeRange: '09:00-10:00', weeks: [], day: 2),
        _course.copyWith(timeRange: '18:00-19:00', weeks: [], day: 7),
        _course.copyWith(timeRange: '17:59-19:00', weeks: [], day: 3),
      ]);
      SemesterReportData report(DateTime start) => SemesterReportData(
        schedule: table,
        semesterStart: start,
        now: DateTime(2027),
        official: (start: _start, end: _at(11 * 24), weeks: 2),
      );
      final s = report(_start);
      expect(s.estimated, isFalse);
      expect(s.early, 2);
      expect(s.evening, 1);
      expect(s.weeks, [4, 3]);
      expect(s.classDays, 7);
      final shifted = report(_at(-168));
      expect(shifted.start, _start);
      expect(shifted.monday, _at(-168));
      expect(shifted.weeks, [4, 4]);
    });

    test('有效课表含隐藏、调课、自建；未识别学期标识不带入图中', () {
      final table = _table([
        _course,
        _course.copyWith(name: '物理'),
      ], term: '隐私学号');
      var edits = const ScheduleEdits();
      final series = edits.series(table).values.toList();
      edits = edits
          .hide(series.last.editId)
          .move(series.first, 1, series.first.copyWith(weeks: [2], day: 4))
          .add(_course.copyWith(name: '日语', day: 1, weeks: [1]));
      final s = _report(edits.apply(table));
      expect(s.weeks, [1, 2]);
      expect(s.term, isNot(contains('隐私')));
      expect(s.estimated, isTrue);
      expect(s.end, _at(13 * 24));
    });

    test('无课程不产生空分母与虚构的最忙日', () {
      final s = _report(_table([]));
      expect(s.timed, 0);
      expect(s.peak, 0);
      expect(s.busiestDate, isNull);
      expect(s.leaders, isEmpty);
    });
  });

  group('学期回顾 · 作业与电量', () {
    test('按截止日选取当学期作业和独立待办，区分逾期、按时、未来及每周实例', () {
      TaskItem task(int hour, {int? done, String? term, bool weekly = false}) =>
          TaskItem(
            title: '隐私待办',
            due: _at(hour),
            completedAt: done == null ? null : _at(done),
            course: term == null ? null : TaskCourse(term, 'id', '隐私课程'),
            weekly: weekly,
          );
      final s = ReportTasks(
        [
          task(-1, done: 1),
          task(0, term: _term, done: 0),
          task(1, done: 2),
          task(10, term: '2025-2026-1', done: 10),
          task(20, weekly: true),
          task(21, done: 30),
          task(47),
          task(48),
        ],
        _term,
        _start,
        _at(24),
        _at(21),
      );
      expect(s.total, 5);
      expect(s.done, 2);
      expect(s.linked, 1);
      expect(s.linkedDone, 1);
      expect(s.overdue, 1);
      expect(s.upcoming, 2);
      expect(s.onTime, 1);
    });
    test('只统计学期内且截至当前的有效降幅，排除上升、过长间隔及余额异常', () {
      final history = _readings({
        -1: 100,
        0: 90,
        24: 87,
        48: 85,
        72: 83,
        75: 120,
        140: 70,
        141: -3,
        142: 68,
        145: 66,
        168: 60,
      });
      final p = ReportPower(history, _start, _at(144), _at(144));
      expect(p.decrease, 7);
      expect(p.drops, 3);
      expect(p.rises, 1);
      expect(p.gaps, 3);
      expect(p.coverage, .5);
      expect(p.covered, const Duration(days: 3));
      final ended = ReportPower(history, _start, _at(144), _at(300));
      expect(ended.decrease, 9);
      expect(ended.coverage, closeTo(75 / 168, .00001));
    });
    test('不足三日、同日多次下降、重复查询掩盖断档或无数据均不推算', () {
      for (final samples in <Map<int, num>>[
        {},
        {0: 99},
        {0: 99, 12: 98, 24: 96, 48: 94},
        {0: 99, 1: 98, 2: 96, 3: 94},
        {0: 99, 71: 99, 72: 90, 96: 89, 120: 88},
        {0: 99, 48: 98, 96: 97},
      ]) {
        final p = ReportPower(_readings(samples), _start, _at(144), _at(144));
        expect(p.decrease, isNull);
      }
      final p = ReportPower(
        _readings({0: 80, 48: 79, 72: 76, 96: 73}),
        _start,
        _at(144),
        _at(96),
      );
      expect(p.decrease, 7);
      expect(p.coverage, 1);
    });
  });

  testWidgets('独立历史页默认脱敏，手动展示仅开放课名，切换档案重置且不读取活动账号', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SemesterReportPage(
          schedule: _table([_course]),
          semesterStart: _at(168),
        ),
      ),
    );
    expect(find.textContaining('2026-09-14'), findsOneWidget);
    expect(find.textContaining('未归档'), findsOneWidget);
    expect(find.text('宿舍电量'), findsNothing);
    expect(find.textContaining('隐私', skipOffstage: false), findsNothing);
    expect(find.text(_course.name), findsNothing);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(find.text(_course.name), findsOneWidget);
    for (final private in [
      _course.room,
      _course.teacher,
      _course.note,
      '隐私课表说明',
    ]) {
      expect(find.textContaining(private), findsNothing);
    }
    await tester.pumpWidget(
      MaterialApp(home: SemesterReportPage(schedule: _table([_course]))),
    );
    expect(find.text(_course.name), findsNothing);
  });

  testWidgets('课表为空时给出入口提示，未归档的当前页可使用本机待办和核验过的宿舍历史', (tester) async {
    SharedPreferences.setMockInitialValues({});
    messenger.setMockMethodCallHandler(backgroundChannel, (call) async => true);
    addTearDown(
      () => messenger.setMockMethodCallHandler(backgroundChannel, null),
    );
    final settings =
        SettingsStore(
            await SharedPreferences.getInstance(),
            FakeCredentialStore(),
          )
          ..account = '隐私账号'
          ..password = '隐私密码'
          ..roomNo = '1001';
    Widget page() => ChangeNotifierProvider.value(
      value: settings,
      child: MaterialApp(home: SemesterReportPage(key: UniqueKey())),
    );
    await tester.pumpWidget(page());
    expect(find.textContaining('还没有课表'), findsOneWidget);
    settings.schedule = _table([_course]);
    final store = TaskStore.of(settings);
    await store.save(
      store.session,
      TaskItem(
        title: '隐私标题',
        note: '隐私待办',
        due: _start,
        completedAt: DateTime(2020),
      ),
    );
    final year = DateTime.now().year - 2;
    final start = DateTime(year, 1, 1);
    final history = _readings({0: 100, 24: 99, 48: 96, 72: 95});
    settings.electricityHistory = history;
    await tester.pumpWidget(page());
    expect(find.text('完成率 100%'), findsOneWidget);
    expect(find.textContaining('隐私'), findsNothing);
    expect(find.text('5.00 度'), findsNothing);
    // Use a completed term so this test has no dependency on the wall clock.
    settings.schedule = _table([_course], term: '历史');
    settings.semesterStart = start;
    settings.resolvedRoom = _room;
    settings.electricityHistory = const [100, 99, 96, 95].indexed.fold(
      const ElectricityHistory(),
      (h, e) => h.record(
        ElectricityBalance(
          degree: '${e.$2}',
          fetchedAt: start.add(Duration(days: e.$1)),
          room: _room,
        ),
      ),
    );
    await tester.pumpWidget(page());
    expect(find.text('5.00 度'), findsOneWidget);
    expect(find.textContaining('隐私'), findsNothing);
  });

  testWidgets('深色窄屏大字体、无时长、超长课名、空课表', (tester) async {
    tester.view.physicalSize = const Size(320, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final long = _course.copyWith(name: '很长的课程' * 80);
    Widget page(List<Course> courses) => MaterialApp(
      theme: AppTheme.dark(),
      home: MediaQuery(
        data: const MediaQueryData(
          size: Size(320, 740),
          textScaler: TextScaler.linear(1.6),
        ),
        child: SemesterReportPage(schedule: _table(courses, slots: [])),
      ),
    );
    await tester.pumpWidget(page([long]));
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(find.text('上课时长未知'), findsOneWidget);
    expect(find.textContaining('时长覆盖率 0%'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(page([]));
    expect(find.textContaining('没有可统计'), findsOneWidget);
    expect(find.textContaining('NaN'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('滚动后的 PNG 包含完整首尾；保存取消、分享失败及原生载荷边界', (tester) async {
    const channel = MethodChannel('newclass/native');
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'shareSemesterReport') {
        throw PlatformException(code: 'share');
      }
      return false;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      MaterialApp(home: SemesterReportPage(schedule: _table([_course]))),
    );
    final poster = tester.getSize(find.byType(ReportPoster));
    expect(poster.height, greaterThan(600));
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -1000),
    );
    await tester.pumpAndSettle();
    Future<void> action(String text) async {
      final count = calls.length;
      await tester.tap(find.text(text));
      for (var i = 0; i < 100 && calls.length == count; i++) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
      }
      await tester.pumpAndSettle();
      expect(calls.length, count + 1);
    }

    await action('保存长图');
    expect(find.text('已取消保存'), findsOneWidget);
    expect(calls.single.method, 'saveExport');
    final args = calls.single.arguments as Map;
    expect(args.keys, unorderedEquals(['bytes', 'name']));
    expect(args['name'], '学期回顾.png');
    final png = args['bytes'] as Uint8List;
    expect(png.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
    await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(png);
      final image = (await codec.getNextFrame()).image;
      expect(image.height, lessThanOrEqualTo(4096));
      expect(
        image.height,
        closeTo(image.width * poster.height / poster.width, 5),
      );
      final bytes = (await image.toByteData())!;
      final stride = 4 * image.width;
      expect(bytes.getUint8(stride * 3 + 7), 255);
      expect(bytes.getUint8(stride * (image.height - 4) + 7), 255);
      image.dispose();
      codec.dispose();
    });
    await action('分享长图');
    expect(calls.last.method, 'shareSemesterReport');
    expect((calls.last.arguments as Map).keys, ['bytes']);
    expect(find.textContaining('分享失败'), findsOneWidget);
  });
}
