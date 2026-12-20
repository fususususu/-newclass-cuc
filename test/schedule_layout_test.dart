import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/data/captcha_ocr.dart';
import 'package:newclass/features/schedule/schedule_layout.dart';
import 'package:newclass/features/schedule/schedule_screen.dart';

void main() {
  group('CaptchaOcr.solveText', () {
    test('solves arithmetic captcha text', () {
      expect(CaptchaOcr.solveText('5+2='), 7);
      expect(CaptchaOcr.solveText('2×8='), 16);
      expect(CaptchaOcr.solveText('9÷3='), 3);
      expect(CaptchaOcr.solveText('7-4='), 3);
      expect(CaptchaOcr.solveText('O+3='), 3);
      expect(CaptchaOcr.solveText('abc 5+2= xyz'), 7);
    });

    test('rejects unusable OCR text', () {
      expect(CaptchaOcr.solveText('abc'), isNull);
      expect(CaptchaOcr.solveText('8/0='), isNull);
    });
  });

  ScheduleRows layout(
    List<ScheduleSlot> slots, {
    List<Course> courses = const [],
  }) => ScheduleRows(
    slots,
    viewport: 550,
    scale: 1,
    courses: layoutScheduleDay(1, courses, slots),
    detailCount: (_) => 1,
  );

  test('休息间隔没有节次，行边界和末行外不会误命中', () {
    final rows = layout(ScheduleSlot.fallback);
    expect(rows.breaks, {2: '午休', 4: '晚休'});
    expect(rows.rowAt(-1), isNull);
    for (var i = 0; i < rows.tops.length; i++) {
      expect(rows.rowAt(rows.tops[i]), i);
      expect(rows.rowAt(rows.bottoms[i] - .01), i);
      if (rows.breaks.containsKey(i)) {
        expect(rows.rowAt(rows.bottoms[i - 1]), isNull);
        expect(rows.rowAt(rows.tops[i] - .01), isNull);
      }
    }
    expect(rows.rowAt(rows.height), isNull);
  });

  test('单节与合并节次的午晚休跟随实际时间，短课间不留空', () {
    final slots = [
      for (final (i, time) in [
        '10:00-10:45',
        '11:00-11:45',
        '13:10-14:45',
        '15:00-16:30',
        '16:40-17:30',
        '18:30-20:10',
      ].indexed)
        ScheduleSlot(
          label: '',
          sections: i < 2 ? [i + 1] : [i * 2 - 1, i * 2],
          timeRange: time,
        ),
    ];
    final rows = layout(slots);
    expect(rows.breaks, {2: '午休', 5: '晚休'});
    expect(rows.bottoms.first, lessThan(rows.bottoms.last - rows.tops.last));
    expect(rows.rowAt(rows.tops.last + 1), 5);
  });

  test('连续课程跨午间时保留整张课卡，未跨越的晚休仍留空', () {
    final rows = layout(
      ScheduleSlot.fallback,
      courses: const [
        Course(name: '实践', day: 1, sections: [3, 4, 5, 6], weeks: [1]),
      ],
    );
    expect(rows.breaks, {4: '晚休'});
    expect(rows.bottoms[1], rows.tops[2]);
    expect(rows.rowAt(rows.bottoms[1]), 2);
  });

  test('原有预设值、自动配色和自定义色在明暗主题中保持清晰', () {
    const original = Course(name: '课程', day: 1, sections: [1, 2], weeks: [1]);
    expect(courseSwatches.take(6).map((s) => s.$2), [
      0xFF2548A0,
      0xFF125E4D,
      0xFF933E18,
      0xFF594499,
      0xFF8F3553,
      0xFF765414,
    ]);
    for (final dark in [false, true]) {
      for (final color in [
        null,
        ...courseSwatches.map((s) => s.$2),
        0xFF22A0D9,
      ]) {
        final course = original.copyWith(colorValue: color);
        final tone = scheduleCourseColors(course, dark: dark);
        final accent = scheduleCourseAccent(course, dark: dark);
        final ink = tone.ink.computeLuminance() + .05;
        final paper = tone.paper.computeLuminance() + .05;
        expect(dark ? ink / paper : paper / ink, greaterThanOrEqualTo(4.5));
        expect(accent, isNot(tone.ink));
        expect(accent, isNot(tone.paper));
        expect(scheduleCourseColors(course.copyWith(day: 2), dark: dark), tone);
      }
    }
  });

  test('courses are placed in the day column they belong to', () {
    expect(scheduleCourseLeft(day: 1, dayWidth: 100, column: 0, columns: 1), 2);
    expect(
      scheduleCourseLeft(day: 2, dayWidth: 100, column: 0, columns: 1),
      102,
    );
    expect(
      scheduleCourseLeft(day: 3, dayWidth: 100, column: 1, columns: 2),
      252,
    );
  });
}
