import 'course.dart';

class ScheduleSlot {
  const ScheduleSlot({
    required this.label,
    required this.sections,
    required this.timeRange,
  });

  final String label;
  final List<int> sections;
  final String timeRange;

  static const fallback = [
    ScheduleSlot(label: '1,2节', sections: [1, 2], timeRange: ''),
    ScheduleSlot(label: '3,4节', sections: [3, 4], timeRange: ''),
    ScheduleSlot(label: '5,6节', sections: [5, 6], timeRange: ''),
    ScheduleSlot(label: '7,8节', sections: [7, 8], timeRange: ''),
    ScheduleSlot(label: '9,10节', sections: [9, 10], timeRange: ''),
  ];

  static String rangeFor(List<ScheduleSlot> slots, List<int> sections) {
    if (sections.isEmpty) return '';
    final first = slots
        .where((s) => s.sections.contains(sections.first))
        .firstOrNull;
    final last = slots
        .where((s) => s.sections.contains(sections.last))
        .firstOrNull;
    final start = first?.timeRange.split('-');
    final end = last?.timeRange.split('-');
    if (start == null || end == null || start.length != 2 || end.length != 2) {
      return '';
    }
    return '${start.first.trim()}-${end.last.trim()}';
  }

  Map<String, dynamic> toJson() => {
    'label': label,
    'sections': sections,
    'timeRange': timeRange,
  };

  factory ScheduleSlot.fromJson(Map<String, dynamic> json) => ScheduleSlot(
    label: '${json['label'] ?? ''}',
    sections: (json['sections'] as List? ?? const [])
        .map((item) => item is num ? item.toInt() : int.tryParse('$item'))
        .whereType<int>()
        .toList(growable: false),
    timeRange: '${json['timeRange'] ?? ''}',
  );
}

final _maxWeekCache = Expando<int>('maxWeek');

class ScheduleData {
  const ScheduleData({
    required this.semester,
    required this.timeModeId,
    required this.weekdays,
    required this.slots,
    required this.courses,
    required this.notes,
    required this.fetchedAt,
    this.currentWeekHint,
    this.weekCount = 0,
  });

  static const weekdayNames = ['星期一', '星期二', '星期三', '星期四', '星期五', '星期六', '星期日'];

  final String semester;
  final String timeModeId;
  final List<String> weekdays;
  final List<ScheduleSlot> slots;
  final List<Course> courses;
  final List<String> notes;
  final DateTime fetchedAt;
  final int? currentWeekHint;

  /// Keep the semester navigable when hiding or moving its final lesson.
  final int weekCount;

  int get maxWeek => _maxWeekCache[this] ??= () {
    var max = weekCount;
    for (final course in courses) {
      for (final week in course.weeks) {
        if (week > max) max = week;
      }
    }
    return max == 0 ? 20 : max;
  }();

  List<Course> coursesFor({required int week, int? day}) => courses
      .where(
        (course) =>
            (course.weeks.isEmpty || course.weeks.contains(week)) &&
            (day == null || course.day == day),
      )
      .toList(growable: false);

  Map<String, dynamic> toJson() => {
    'semester': semester,
    'timeModeId': timeModeId,
    'weekdays': weekdays,
    'slots': slots.map((slot) => slot.toJson()).toList(),
    'courses': courses.map((course) => course.toJson()).toList(),
    'notes': notes,
    'fetchedAt': fetchedAt.toIso8601String(),
    if (currentWeekHint != null) 'currentWeekHint': currentWeekHint,
    if (weekCount > 0) 'weekCount': weekCount,
  };

  factory ScheduleData.fromJson(Map<String, dynamic> json) => ScheduleData(
    semester: '${json['semester'] ?? ''}',
    timeModeId: '${json['timeModeId'] ?? ''}',
    weekdays: (json['weekdays'] as List? ?? const [])
        .map((item) => '$item')
        .toList(growable: false),
    slots: (json['slots'] as List? ?? const [])
        .whereType<Map>()
        .map((item) => ScheduleSlot.fromJson(Map<String, dynamic>.from(item)))
        .toList(growable: false),
    courses: (json['courses'] as List? ?? const [])
        .whereType<Map>()
        .map((item) => Course.fromJson(Map<String, dynamic>.from(item)))
        .toList(growable: false),
    notes: (json['notes'] as List? ?? const [])
        .map((item) => '$item')
        .toList(growable: false),
    fetchedAt:
        DateTime.tryParse('${json['fetchedAt'] ?? ''}') ?? DateTime.now(),
    currentWeekHint: (json['currentWeekHint'] as num?)?.toInt(),
    weekCount: (json['weekCount'] as num?)?.toInt() ?? 0,
  );
}

class SemesterCalendar {
  const SemesterCalendar._();

  /// 协和校历已知学期开学上课日；未知学年按 8 月底/2 月下旬估算。
  /// 周次永远由开学日推算，绝不把同步当周当作第 1 周。
  static const _knownStarts = {
    '2026-2027-1': (2026, 8, 31),
    '2026-2027-2': (2027, 2, 22),
  };

  static DateTime defaultStart(String semester, {DateTime? now}) {
    final known = _knownStarts[semester];
    if (known != null) return DateTime(known.$1, known.$2, known.$3);
    var match = RegExp(r'^(\d{4})-(\d{4})-([12])$').firstMatch(semester);
    if (match == null) {
      // 学期解析失败时按当前日期所属学期推算，仍不用本周冒充开学周。
      final today = now ?? DateTime.now();
      final year = today.month >= 8 ? today.year : today.year - 1;
      final term = today.month >= 8 || today.month == 1 ? 1 : 2;
      match = RegExp(r'^(\d{4})-(\d{4})-([12])$')
          .firstMatch('$year-${year + 1}-$term');
    }
    final year = int.parse(match!.group(1)!);
    final term = match.group(3)!;
    final base = term == '1' ? DateTime(year, 8, 31) : DateTime(year + 1, 2, 22);
    return mondayOf(base);
  }

  static DateTime mondayOf(DateTime date) {
    final day = DateTime(date.year, date.month, date.day);
    return day.subtract(Duration(days: day.weekday - DateTime.monday));
  }

  static DateTime mondayOnOrAfter(DateTime date) {
    final day = DateTime(date.year, date.month, date.day);
    final delta = (DateTime.monday - day.weekday) % 7;
    return day.add(Duration(days: delta));
  }

  static DateTime startOfWeek(DateTime semesterStart, int week) {
    return mondayOf(semesterStart).add(Duration(days: (week - 1) * 7));
  }

  static int weekForDate(DateTime date, DateTime semesterStart) {
    final start = mondayOf(semesterStart);
    final day = DateTime(date.year, date.month, date.day);
    final diff = day.difference(start).inDays;
    if (diff < 0) return 1;
    return diff ~/ 7 + 1;
  }
}
