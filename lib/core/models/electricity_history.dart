import 'dart:convert';

import 'electricity_balance.dart';
import 'room_ref.dart';

/// One run of equal displayed readings. Neither timestamp is a meter timestamp.
class ElectricityReading {
  const ElectricityReading._(this.degree, this.firstSeen, this.lastSeen);

  final double degree;
  final DateTime firstSeen;
  final DateTime lastSeen;

  Map<String, dynamic> toJson() => {
    'degree': degree,
    'firstSeen': firstSeen.toUtc().toIso8601String(),
    'lastSeen': lastSeen.toUtc().toIso8601String(),
  };
}

class ElectricityChange {
  const ElectricityChange(this.before, this.after);

  final ElectricityReading before;
  final ElectricityReading after;

  DateTime get detectedAt => after.firstSeen;
  double get delta => after.degree - before.degree;
  bool get possibleRecharge => delta > 0;
  Duration get elapsed => detectedAt.difference(before.firstSeen);
  bool get missingData =>
      detectedAt.difference(before.lastSeen) > ElectricityHistory.maxGap;
}

class ElectricityEstimate {
  const ElectricityEstimate._(
    this.dailyUsage,
    this.remainingDays,
    this.unusual,
  );

  final double dailyUsage;
  final double remainingDays;
  final bool unusual;
  double get weeklyUsage => dailyUsage * 7;

  String? get advisory {
    if (remainingDays <= 2) {
      return '按近期用电估算，剩余电量约可用 ${remainingDays.toStringAsFixed(1)} 天，请及时核对余额。';
    }
    if (unusual) return '按多日读数估算，近期用电量异常偏高，请核对电量变化。';
    return null;
  }
}

class ElectricityHistory {
  const ElectricityHistory() : roomKey = null, readings = const [];

  ElectricityHistory._(this.roomKey, List<ElectricityReading> values)
    : readings = List.unmodifiable(values);

  static const capacity = 512;
  static const maxGap = Duration(hours: 48);
  static const _maxAge = Duration(hours: 36);
  static const _week = Duration(days: 7);

  final String? roomKey;
  final List<ElectricityReading> readings;

  static String? keyFor(RoomRef? room) {
    if (room == null) return null;
    final ids = [
      room.sysid,
      room.areaid,
      room.districtid,
      room.buildid,
      room.floorid,
      room.roomid,
    ].map((id) => id.trim()).toList();
    if (ids.any((id) => id.isEmpty)) return null;
    return jsonEncode(ids);
  }

  DateTime? get lastQueriedAt => readings.lastOrNull?.lastSeen;
  DateTime? get lastChangedAt =>
      readings.length < 2 ? null : readings.last.firstSeen;

  Iterable<ElectricityChange> get changes sync* {
    for (var i = 1; i < readings.length; i++) {
      yield ElectricityChange(readings[i - 1], readings[i]);
    }
  }

  // Compare at the same precision as ElectricityBalance.displayDegree.
  static double? _degree(Object? value) {
    final number = double.tryParse('$value');
    if (number == null || !number.isFinite) return null;
    return double.parse(number.toStringAsFixed(2));
  }

  ElectricityHistory record(ElectricityBalance balance) {
    final key = keyFor(balance.room);
    final degree = _degree(balance.degree);
    final at = balance.fetchedAt.toLocal();
    if (key == null || degree == null) return this;
    if (lastQueriedAt != null && !at.isAfter(lastQueriedAt!)) return this;
    final next = key == roomKey ? readings.toList() : <ElectricityReading>[];
    _append(next, ElectricityReading._(degree, at, at));
    return ElectricityHistory._(key, next);
  }

  static void _append(
    List<ElectricityReading> values,
    ElectricityReading reading,
  ) {
    final last = values.lastOrNull;
    if (last != null) {
      if (!reading.firstSeen.isAfter(last.lastSeen)) return;
      if (last.degree == reading.degree) {
        values.last = ElectricityReading._(
          last.degree,
          last.firstSeen,
          reading.lastSeen,
        );
        return;
      }
    }
    values.add(reading);
    if (values.length > capacity) values.removeAt(0);
  }

  Map<String, dynamic> toJson() => {
    'roomKey': roomKey,
    'readings': readings.map((value) => value.toJson()).toList(),
  };

  factory ElectricityHistory.fromJson(Map<String, dynamic> json) {
    final key = json['roomKey'];
    final raw = json['readings'];
    if (key is! String || key.isEmpty || raw is! List) {
      return const ElectricityHistory();
    }
    final values = <ElectricityReading>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final degree = _degree(item['degree']);
      final first = DateTime.tryParse('${item['firstSeen']}')?.toLocal();
      final last = DateTime.tryParse('${item['lastSeen']}')?.toLocal();
      if (degree == null ||
          first == null ||
          last == null ||
          last.isBefore(first)) {
        continue;
      }
      _append(values, ElectricityReading._(degree, first, last));
    }
    if (values.isEmpty) return const ElectricityHistory();
    return ElectricityHistory._(key, values);
  }

  bool isStale(DateTime now) {
    final last = readings.lastOrNull;
    return last != null &&
        (now.isBefore(last.lastSeen) ||
            now.difference(last.firstSeen) > _maxAge);
  }

  /// Use elapsed time between *changes*, so polling a delayed reading more
  /// frequently cannot turn a day's consumption into a few minutes' usage.
  ElectricityEstimate? estimate(DateTime now) {
    if (readings.length < 4 || isStale(now)) return null;
    final end = readings.last.firstSeen;
    var usage = 0.0;
    var span = Duration.zero;
    final dropDays = <DateTime>{};
    final baselineDays = <DateTime>{};
    var recentUsage = 0.0;
    var recentSpan = Duration.zero;
    var recentContinuous = true;
    for (var i = readings.length - 1; i > 0; i--) {
      final change = ElectricityChange(readings[i - 1], readings[i]);
      if (end.difference(change.before.firstSeen) > _week ||
          change.elapsed > maxGap) {
        break;
      }
      if (change.possibleRecharge) {
        if (recentSpan < const Duration(days: 1)) recentContinuous = false;
        continue;
      }
      usage -= change.delta;
      span += change.elapsed;
      final at = change.detectedAt;
      final day = DateTime(at.year, at.month, at.day);
      dropDays.add(day);
      if (recentSpan < const Duration(days: 1)) {
        recentSpan = span;
        recentUsage = usage;
      } else {
        baselineDays.add(day);
      }
    }
    const minimum = Duration(days: 3);
    if (dropDays.length < 3 ||
        span < minimum ||
        !usage.isFinite ||
        usage <= 0) {
      return null;
    }
    double perDay(double amount, Duration duration) =>
        amount * Duration.microsecondsPerDay / duration.inMicroseconds;
    final daily = perDay(usage, span);
    final balance = readings.last.degree;
    final remaining = balance <= 0 ? 0.0 : balance / daily;
    if (!daily.isFinite || !remaining.isFinite) return null;

    // Compare a full recent day with a separate multi-day baseline. A single
    // burst after a string of duplicate queries is not a per-hour rate.
    var unusual = false;
    final baselineSpan = span - recentSpan;
    if (recentContinuous &&
        recentSpan <= maxGap &&
        baselineSpan >= minimum &&
        baselineDays.length >= 3) {
      final recent = perDay(recentUsage, recentSpan);
      final baseline = perDay(usage - recentUsage, baselineSpan);
      unusual = recent >= 2 * baseline && recent - baseline >= 3;
    }
    return ElectricityEstimate._(daily, remaining, unusual);
  }

  String? advisory(DateTime now) => estimate(now)?.advisory;
}
