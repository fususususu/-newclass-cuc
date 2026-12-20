/// The portal follows Beijing time even if the device changes time zones.
abstract final class ScheduleWindow {
  static const _offset = Duration(hours: 8);
  static const message = '21:00 至次日 06:00 暂停教务同步，早上 6 点后可重试';

  static bool paused(DateTime instant) {
    final hour = instant.toUtc().add(_offset).hour;
    return hour >= 21 || hour < 6;
  }

  static Duration untilMorning(DateTime instant) {
    final local = instant.toUtc().add(_offset);
    final day = local.day + (local.hour >= 6 ? 1 : 0);
    return DateTime.utc(local.year, local.month, day, 6).difference(local);
  }
}
