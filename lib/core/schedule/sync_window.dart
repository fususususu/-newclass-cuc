/// 协和教务全天可同步，不再限制更新时间（原版 21:00–06:00 暂停已取消）。
abstract final class ScheduleWindow {
  static const message = '教务同步全天可用';

  static bool paused(DateTime instant) => false;

  static Duration untilMorning(DateTime instant) => Duration.zero;
}
