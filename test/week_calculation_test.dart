import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/models/schedule_data.dart';

void main() {
  test('当前周由协和校历开学日推算，不默认第一周', () {
    final fall = SemesterCalendar.defaultStart('2026-2027-1');
    expect(fall, DateTime(2026, 8, 31));
    expect(SemesterCalendar.weekForDate(DateTime(2026, 8, 31), fall), 1);
    expect(SemesterCalendar.weekForDate(DateTime(2026, 9, 6), fall), 1);
    expect(SemesterCalendar.weekForDate(DateTime(2026, 9, 7), fall), 2);
    // 2026-12-21 同步课表时应为第 17 周，而非第一周
    expect(SemesterCalendar.weekForDate(DateTime(2026, 12, 21), fall), 17);
    // 寒假期间超过教学周，currentWeek 层钳制到最后一周
    expect(SemesterCalendar.weekForDate(DateTime(2027, 2, 1), fall), 23);
  });

  test('第二学期按 2027-02-22 上课推算', () {
    final spring = SemesterCalendar.defaultStart('2026-2027-2');
    expect(spring, DateTime(2027, 2, 22));
    expect(SemesterCalendar.weekForDate(DateTime(2027, 2, 22), spring), 1);
    expect(SemesterCalendar.weekForDate(DateTime(2027, 3, 1), spring), 2);
  });

  test('学期未知时按日期所属学期推算，不用本周冒充开学周', () {
    expect(
      SemesterCalendar.defaultStart('', now: DateTime(2026, 12, 21)),
      DateTime(2026, 8, 31),
    );
    expect(
      SemesterCalendar.defaultStart('', now: DateTime(2027, 3, 10)),
      DateTime(2027, 2, 22),
    );
  });
}
