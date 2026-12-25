import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/schedule/today_agenda.dart';
import 'package:newclass/features/schedule/lesson_countdown.dart';
import 'package:newclass/theme/app_theme.dart';

const course = Course(
  name: '中国近现代史纲要',
  day: 1,
  sections: [5, 6],
  weeks: [1],
  timeRange: '14:00-15:40',
  room: '河西A1-403',
);

Future<void> pumpCard(
  WidgetTester tester,
  DateTime now, {
  Course item = course,
  ThemeData? theme,
  double width = 350,
  double scale = 1,
  VoidCallback? tap,
  VoidCallback? hold,
}) async {
  final agenda = TodayAgenda(
    schedule: ScheduleData(
      semester: '2026-2027-1',
      timeModeId: 'test',
      weekdays: ScheduleData.weekdayNames,
      slots: const [],
      courses: [item],
      notes: const [],
      fetchedAt: now,
    ),
    semesterStart: DateTime(2026, 12, 7),
    now: now,
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: theme ?? AppTheme.light(),
      themeAnimationDuration: Duration.zero,
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: SingleChildScrollView(
            child: SizedBox(
              width: width,
              child: LessonCountdown(
                lesson: agenda.focus!,
                now: now,
                onTap: tap ?? () {},
                onLongPress: hold ?? () {},
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('按课表时钟切换日夜，深色模式始终使用夜景', (tester) async {
    for (final (hour, minute, dark, scene) in [
      (5, 59, false, 'night'),
      (6, 0, false, 'day'),
      (17, 59, false, 'day'),
      (18, 0, false, 'night'),
      (12, 0, true, 'night'),
    ]) {
      await pumpCard(
        tester,
        DateTime(2026, 12, 7, hour, minute),
        item: course.copyWith(timeRange: '18:00-19:40'),
        theme: dark ? AppTheme.dark() : AppTheme.light(),
      );
      final images = tester
          .widgetList<DecoratedBox>(find.byType(DecoratedBox))
          .map((box) => box.decoration)
          .whereType<BoxDecoration>()
          .map((d) => d.image?.image)
          .whereType<ResizeImage>()
          .map((r) => r.imageProvider)
          .whereType<AssetImage>();
      expect(images.single.assetName, 'assets/xiehe_$scene.webp');
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('分钟刷新只更新文字和进度，复用已绘制的校园背景', (tester) async {
    await pumpCard(tester, DateTime(2026, 12, 7, 15, 22));
    final art = find
        .descendant(
          of: find.byType(LessonCountdown),
          matching: find.byType(RepaintBoundary),
        )
        .first;
    final boundary = tester.renderObject<RenderRepaintBoundary>(art);
    final picture = boundary.debugLayer!.firstChild;
    expect(picture, isNotNull);
    await pumpCard(tester, DateTime(2026, 12, 7, 15, 23));
    expect(find.text('17 分钟后下课'), findsOneWidget);
    expect(
      tester.renderObject<RenderRepaintBoundary>(art).debugLayer!.firstChild,
      same(picture),
    );
  });

  testWidgets('开课前后卡片高度稳定，课程详情和长按菜单独立响应', (tester) async {
    var taps = 0;
    var holds = 0;
    await pumpCard(tester, DateTime(2026, 12, 7, 13, 42));
    final card = find.byType(LessonCountdown);
    final height = tester.getSize(card).height;
    expect(find.text('18 分钟后上课'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await pumpCard(
      tester,
      DateTime(2026, 12, 7, 15, 22),
      tap: () => taps++,
      hold: () => holds++,
    );
    expect(tester.getSize(card).height, height);
    expect(find.text('进行中'), findsOneWidget);
    expect(find.text('18 分钟后下课'), findsOneWidget);
    expect(find.text('14:00 – 15:40'), findsOneWidget);
    expect(find.text(course.room), findsOneWidget);
    final progress = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(progress.value, .82);
    expect(progress.semanticsLabel, '课程进度');
    await tester.tap(find.text(course.room));
    await tester.longPress(find.text('进行中'));
    expect((taps, holds), (1, 1));
  });

  testWidgets('窄屏大字下保留长课名、地点和空教室的节次提示', (tester) async {
    for (final room in ['', '旗山校区河西教学楼A1-403多媒体教室']) {
      final item = course.copyWith(name: '中国近现代史纲要与社会实践专题研讨课程', room: room);
      await pumpCard(
        tester,
        DateTime(2026, 12, 7, 14),
        width: 260,
        scale: 2,
        item: item,
      );
      expect(tester.takeException(), isNull);
      expect(find.text(item.name, findRichText: true), findsOneWidget);
      expect(find.text(room.isEmpty ? item.periodLabel : room), findsOneWidget);
      expect(find.text('1 小时 40 分钟后下课'), findsOneWidget);
    }
  });
}
