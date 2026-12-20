import '../core/models/schedule_data.dart';
import 'schedule_api.dart';

DateTime classroomToday(DateTime instant) {
  final local = instant.toUtc().add(const Duration(hours: 8));
  return DateTime(local.year, local.month, local.day);
}

String classroomDate(DateTime date) =>
    '${date.year}-${date.month}-${date.day.toString().padLeft(2, '0')}';

// Quick choices used by the mobile portal. Custom ranges concatenate nodeName.
const classroomPeriods = {'M': '上午', 'A': '下午', 'E': '晚上', 'allday': '全天'};

String classroomRange(int start, int end) =>
    '${start.toString().padLeft(2, '0')}${end.toString().padLeft(2, '0')}';

(int, int)? _sections(String value) {
  final m = RegExp(r'^(\d{2})(\d{2})(?:小节|节)?$').firstMatch(value);
  if (m == null) return null;
  final a = int.parse(m[1]!), b = int.parse(m[2]!);
  return a > 0 && b >= a ? (a, b) : null;
}

String classroomPeriodLabel(String value) {
  final range = _sections(value);
  if (range == null) return classroomPeriods[value] ?? value;
  final (a, b) = range;
  return a == b ? '第 $a 节' : '第 $a–$b 节';
}

String currentClassroomPeriod(DateTime instant, List<ScheduleSlot> slots) {
  final local = instant.toUtc().add(const Duration(hours: 8));
  final minute = local.hour * 60 + local.minute;
  for (final slot in slots) {
    final time = _clock(slot.timeRange);
    if (time == null ||
        minute < time.$1 ||
        minute >= time.$2 ||
        slot.sections.isEmpty) {
      continue;
    }
    final a = slot.sections.first, b = slot.sections.last;
    if (a > 0 && b < 100 && b >= a && b - a + 1 == slot.sections.length) {
      return classroomRange(a, b);
    }
  }
  return local.hour < 12
      ? 'M'
      : local.hour < 18
      ? 'A'
      : 'E';
}

DateTime? classroomResponseDate(Object? raw) {
  final match = RegExp(r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})(?:$|[ T])')
      .firstMatch('$raw');
  if (match == null) return null;
  final y = int.parse(match[1]!),
      m = int.parse(match[2]!),
      d = int.parse(match[3]!);
  final date = DateTime(y, m, d);
  return date.year == y && date.month == m && date.day == d ? date : null;
}

class ClassroomOptions {
  const ClassroomOptions({this.nodes = const [], this.lastDate});
  final List<int> nodes;
  final DateTime? lastDate;

  factory ClassroomOptions.parse(List nodes, List dates) {
    final sections = <int>{};
    for (final item in nodes.whereType<Map>()) {
      final n = int.tryParse('${item['nodeName']}');
      if (n != null && n > 0 && n < 100) sections.add(n);
    }
    final first = dates.firstOrNull;
    final last = first is Map ? classroomResponseDate(first['endDate']) : null;
    return ClassroomOptions(nodes: sections.toList()..sort(), lastDate: last);
  }

  void validate(DateTime today, DateTime date, String node) {
    if (date.isBefore(today) || date.isAfter(lastDate ?? today)) {
      throw const ScheduleException('日期超出当前可查询范围');
    }
    if (classroomPeriods.containsKey(node)) return;
    if (nodes.isEmpty && node == '0102') return;
    final range = _sections(node);
    if (node.length != 4 ||
        range == null ||
        !nodes.contains(range.$1) ||
        !nodes.contains(range.$2)) {
      throw const ScheduleException('请重新选择可用节次');
    }
  }
}

int? _floor(String name) {
  final explicit = RegExp(r'(\d{1,2}|[一二三四五六七八九十])[楼层]').firstMatch(name);
  if (explicit != null) {
    final number = explicit[1]!;
    final floor = int.tryParse(number) ?? '一二三四五六七八九十'.indexOf(number) + 1;
    return floor > 0 ? floor : null;
  }
  // Local examples include 1316, 笃行楼224, 敏行楼B101 and IM201.
  final digits = RegExp(r'(?:^|\D)\d?([1-9])\d{2}(?!\d)').firstMatch(name);
  return digits == null ? null : int.parse(digits[1]!);
}

(int, int)? _clock(String value) {
  final m = RegExp(
    r'^([01]?\d|2[0-3]):([0-5]\d)\s*[-–~至]\s*([01]?\d|2[0-3]):([0-5]\d)$',
  ).firstMatch(value.trim());
  if (m == null) return null;
  int minutes(int i) => int.parse(m[i]!) * 60 + int.parse(m[i + 1]!);
  return minutes(1) < minutes(3) ? (minutes(1), minutes(3)) : null;
}

// Count only fully covered slots with known times. Do not extrapolate through
// partial slots, breaks, missing bells or the rest of the day.
int? classroomMinutes(String period, List<ScheduleSlot> slots) {
  final clock = _clock(period);
  if (clock != null) return clock.$2 - clock.$1;
  final range = _sections(period);
  if (range == null) return null;
  final remaining = {for (int i = range.$1; i <= range.$2; i++) i};
  var total = 0, end = 0;
  for (final slot in slots) {
    if (!slot.sections.any(remaining.contains)) continue;
    final time = _clock(slot.timeRange);
    if (time == null ||
        time.$1 < end ||
        !slot.sections.every(remaining.contains)) {
      return null;
    }
    remaining.removeAll(slot.sections);
    total += time.$2 - time.$1;
    end = time.$2;
  }
  return remaining.isEmpty ? total : null;
}

String _text(Object? value) =>
    value is String || value is int ? '$value'.trim() : '';

class IdleClassroom {
  const IdleClassroom._(
    this.id,
    this.building,
    this.name,
    this.number,
    this.floor,
    this.seats,
    this.period,
    this.minutes,
  );
  final String id, building, name, number, period;
  final int? floor, seats, minutes;

  static List<IdleClassroom> parse(List data, List<ScheduleSlot> slots) {
    final rooms = <IdleClassroom>[];
    final seen = <(String, String)>{};
    var malformed = false;
    for (final group in data) {
      if (group is! Map || group['classroomList'] is! List) {
        malformed = true;
        continue;
      }
      final building = _text(group['teachingBuildingName']);
      final buildingId = _text(group['teachingBuildingId']);
      for (final room in group['classroomList'] as List) {
        if (room is! Map ||
            _text(room['classroomname']).isEmpty ||
            building.isEmpty) {
          malformed = true;
          continue;
        }
        final name = _text(room['classroomname']);
        final number = _text(room['classroomnumber']);
        final roomId = _text(room['classroomId']);
        final id =
            '${buildingId.isEmpty ? building : buildingId}/${roomId.isEmpty ? name : roomId}';
        final period = _text(room['idletime']);
        if (!seen.add((id, period))) continue;
        final seats = int.tryParse(_text(room['seatnumber']));
        rooms.add(
          IdleClassroom._(
            id,
            building,
            name,
            number,
            _floor(name),
            seats != null && seats > 0 ? seats : null,
            period,
            classroomMinutes(period, slots),
          ),
        );
      }
    }
    if (malformed && rooms.isEmpty) throw const ScheduleException('教室列表格式异常');
    return rooms;
  }
}

List<IdleClassroom> filterClassrooms(
  List<IdleClassroom> rooms, {
  String search = '',
  String? building,
  int? floor,
  int minSeats = 0,
  String? period,
  Set<String> favorites = const {},
  bool favoritesOnly = false,
}) {
  final query = search.trim().toLowerCase();
  final matches = rooms
      .where(
        (room) =>
            (building == null || room.building == building) &&
            (floor == null || room.floor == floor) &&
            (room.seats ?? 0) >= minSeats &&
            (period == null || room.period == period) &&
            (!favoritesOnly || favorites.contains(room.id)) &&
            (query.isEmpty ||
                '${room.building} ${room.name} ${room.number}'
                    .toLowerCase()
                    .contains(query)),
      )
      .toList();
  matches.sort((a, b) {
    final saved =
        (favorites.contains(b.id) ? 1 : 0) - (favorites.contains(a.id) ? 1 : 0);
    if (saved != 0) return saved;
    final duration = (b.minutes ?? 0).compareTo(a.minutes ?? 0);
    if (duration != 0) return duration;
    final seats = (b.seats ?? 0).compareTo(a.seats ?? 0);
    if (seats != 0) return seats;
    final byName = '${a.building}/${a.name}'.compareTo(
      '${b.building}/${b.name}',
    );
    return byName == 0 ? a.period.compareTo(b.period) : byName;
  });
  return matches;
}
