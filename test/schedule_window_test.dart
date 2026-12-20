import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/schedule/sync_window.dart';

void main() {
  test('协和教务同步全天可用，无时间限制', () {
    for (final hour in [0, 3, 6, 12, 21, 23]) {
      expect(ScheduleWindow.paused(DateTime.utc(2026, 12, 21, hour)), isFalse);
    }
    expect(
      ScheduleWindow.untilMorning(DateTime.utc(2026, 12, 21, 3)),
      Duration.zero,
    );
  });
}
