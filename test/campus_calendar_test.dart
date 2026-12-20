import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/features/calendar/calendar_data.dart';
import 'package:newclass/features/calendar/calendar_store.dart';
import 'package:newclass/features/calendar/campus_calendar.dart';
import 'package:shared_preferences/shared_preferences.dart';

String feed({int day = 1}) => jsonEncode({
  'version': 1,
  'updated': DateTime.utc(2026, 1, day).toIso8601String(),
  'source': schoolSource,
  'calendars': [builtInYear],
});

void main() {
  // 内置校历为协和学院 2026-2027 学年官方校历。
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('恢复备份替换已加载的个人倒计时并重发桌面，不重复旧项', () async {
    final prefs = await SharedPreferences.getInstance();
    final today = DateTime(2026, 12, 14);
    final sent = <List<Map<String, dynamic>>>[];
    final calendar = CalendarStore(
      clock: () => today,
      publish: (rows) async => sent.add(rows),
    );
    addTearDown(calendar.dispose);
    await calendar.save(
      replacement: CalendarEvent(EventKind.custom, '旧活动', today),
    );
    await prefs.setString(
      CalendarStore.customKey,
      jsonEncode([CalendarEvent(EventKind.custom, '新活动', today).toItem()]),
    );
    await calendar.reloadCustom();
    await calendar.reloadCustom();
    expect(
      calendar
          .events(today)
          .where((e) => e.kind == EventKind.custom)
          .single
          .title,
      '新活动',
    );
    expect(sent.last.map((e) => e['title']), isNot(contains('旧活动')));
    await prefs.remove(CalendarStore.customKey);
    await calendar.reloadCustom();
    expect(sent.last.map((e) => e['title']), isNot(contains('新活动')));
  });

  test('学期与寒暑假按本地日期包含首尾，节日不推定停课', () {
    expect(schoolTerm('2026-2027-1'), (
      start: DateTime(2026, 8, 31),
      end: DateTime(2027, 1, 15),
      weeks: 20,
    ));
    expect(schoolTerm('2026-2027-2')?.weeks, 19);
    expect(schoolTerm('2026-2028-2'), isNull);
    expect(schoolTerm('2027-2028-1'), isNull);
    expect(isVacation(DateTime(2027, 1, 1)), isFalse);
    expect(isVacation(DateTime(2027, 1, 15, 23, 59)), isFalse);
    expect(isVacation(DateTime(2027, 1, 16).toUtc()), isTrue);
    expect(isVacation(DateTime(2027, 2, 20, 23, 59)), isTrue);
    expect(isVacation(DateTime(2027, 2, 21)), isFalse);
    expect(isVacation(DateTime(2027, 8, 28)), isTrue);
    expect(isVacation(DateTime(2027, 8, 31)), isTrue);
    expect(isVacation(DateTime(2027, 9, 1)), isFalse);
    expect(
      daysBetween(DateTime(2026, 12, 14, 23, 59), DateTime(2027, 1, 16)),
      33,
    );
    expect(daysBetween(DateTime(2028, 2, 28), DateTime(2028, 3)), 2);
  });

  test('校历投影只含当前与未来事件，区间进度和暂定标志准确', () {
    final store = CalendarStore();
    final now = DateTime(2027, 2, 1);
    final events = store.events(now);
    expect(events.first.title, '寒假');
    expect(events.first.status(now), '第 17 天 / 共 36 天');
    expect(events.last.toItem(), {
      'title': '暑假',
      'date': '2027-07-04',
      'end': '2027-08-31',
      'tentative': false,
    });
    expect(
      events.firstWhere((event) => event.kind == EventKind.opening).status(now),
      '还有 21 天',
    );
    expect(
      store.events(DateTime(2027, 2, 22)).first.status(DateTime(2027, 2, 22)),
      '今天',
    );
    expect(store.events(DateTime(2027, 9)), isEmpty);
    expect(
      store
          .events(now, includePast: true)
          .where((e) => e.kind == EventKind.makeup),
      isEmpty,
    );
  });

  test('无效日期、缺失假期与错误周数被拒绝', () {
    for (final raw in [
      feed().replaceFirst('2027-02-20', '2027-02-30'),
      feed().replaceFirst('寒假', '暑假'),
      feed().replaceFirst('"weeks":20', '"weeks":21'),
      feed().replaceFirst('2027-02-20', '2027-02-22'),
    ]) {
      expect(() => CalendarFeed.decode(raw), throwsA(anything));
    }
  });

  test('合并并发刷新，日内限频，损坏或回退更新均保留有效缓存', () async {
    var attempts = 0;
    var now = DateTime(2026, 12, 14);
    final current = feed(day: 2).replaceFirst('2027-08-31', '2027-08-30');
    var remote = current;
    final snapshots = <List<Map<String, dynamic>>>[];
    final store = CalendarStore(
      download: () async {
        attempts++;
        return remote;
      },
      clock: () => now,
      publish: (items) async {
        snapshots.add(items);
      },
    );
    addTearDown(store.dispose);
    await Future.wait([store.refresh(), store.refresh()]);
    await store.refresh();
    expect(attempts, 1);
    expect(snapshots.last.last['end'], '2027-08-30');
    expect(store.vacation(DateTime(2027, 8, 30)), isTrue);
    remote = 'not calendar';
    now = DateTime(2026, 12, 20, 23, 59);
    await store.refresh();
    expect(attempts, 1);
    now = DateTime(2026, 12, 21);
    await store.refresh();
    expect(store.failed, isTrue);
    now = DateTime(2026, 12, 21, 23);
    await store.refresh();
    expect(attempts, 2);
    now = DateTime(2026, 12, 22);
    await store.refresh();
    expect(attempts, 3);
    remote = feed();
    await store.refresh(force: true);
    expect(attempts, 4);
    expect(store.failed, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(CalendarStore.cacheKey), current);
    final restored = CalendarStore(publish: (_) async {});
    await restored.load();
    expect(restored.vacation(DateTime(2027, 8, 30)), isTrue);
  });

  test('本地自定义事件独立存储，编辑与删除均重新发布', () async {
    SharedPreferences.setMockInitialValues({CalendarStore.cacheKey: 'broken'});
    var latest = <Map<String, dynamic>>[];
    CalendarStore make() => CalendarStore(
      clock: () => DateTime(2026, 12, 14),
      publish: (items) async {
        latest = items;
      },
    );
    final store = make();
    final event = CalendarEvent(
      EventKind.custom,
      '答辩',
      DateTime(2026, 12, 13),
      end: DateTime(2026, 12, 15),
    );
    await store.save(replacement: event);
    expect(latest.first, event.toItem());
    final restored = make();
    await restored.load();
    final original = restored.events(DateTime(2026, 12, 14)).first;
    expect(original.title, '答辩');
    final moved = CalendarEvent(
      EventKind.custom,
      '毕业答辩',
      DateTime(2026, 12, 16),
    );
    await restored.save(original: original, replacement: moved);
    expect(latest.first, moved.toItem());
    await restored.save(original: moved);
    expect(latest.first['title'], '元旦');
  });

  testWidgets('午夜自动移除过期事件并发布，未到刷新间隔不下载', (tester) async {
    var now = DateTime(2027, 1, 1, 23, 59, 59);
    var count = 0;
    var first = '';
    final store = CalendarStore(
      clock: () => now,
      download: () async {
        count++;
        return feed();
      },
      publish: (items) async {
        first = items.first['title'];
      },
    );
    await store.refresh();
    expect(first, '元旦');
    now = DateTime(2027, 1, 2);
    await tester.pump(const Duration(seconds: 1));
    expect(first, '寒假');
    expect(count, 1);
    store.dispose();
  });

  testWidgets('首页摘要进入校历，新增、编辑、删除自定义倒计时', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 740));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: CalendarCard(now: DateTime(2026, 12, 14))),
      ),
    );
    expect(find.text('距周末 5 天'), findsOneWidget);
    expect(find.text('还有 33 天'), findsOneWidget);
    await tester.tap(find.text('校历倒计时'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加倒计时'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('请输入名称'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '期末考');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('期末考'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '期末考一');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('期末考一'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认删除'));
    await tester.pumpAndSettle();
    expect(find.text('期末考一'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
