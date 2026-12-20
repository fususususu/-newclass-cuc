class Course {
  const Course({
    required this.name,
    required this.day,
    required this.sections,
    required this.weeks,
    this.teacher = '',
    this.room = '',
    this.rawWeeks = '',
    this.rawPeriod = '',
    this.flag = '',
    this.timeLabel = '',
    this.timeRange = '',
    this.note = '',
    this.colorValue,
    this.editId = '',
    this.movedFromWeek,
    this.makeupFrom,
  });

  final String name;
  final String teacher;
  final String room;
  final int day;
  final List<int> sections;
  final List<int> weeks;
  final String rawWeeks;
  final String rawPeriod;
  final String flag;
  final String timeLabel;
  final String timeRange;
  final String note;
  final int? colorValue;

  /// Identifies the series even after renaming it or moving one occurrence.
  final String editId;
  final int? movedFromWeek;

  /// A projected occurrence cannot be moved independently of its date rule.
  final DateTime? makeupFrom;

  Course copyWith({
    String? name,
    String? teacher,
    String? room,
    int? day,
    List<int>? sections,
    List<int>? weeks,
    String? flag,
    String? timeLabel,
    String? timeRange,
    String? note,
    int? colorValue,
    bool clearColor = false,
    String? editId,
    int? movedFromWeek,
    DateTime? makeupFrom,
  }) => Course(
    name: name ?? this.name,
    teacher: teacher ?? this.teacher,
    room: room ?? this.room,
    day: day ?? this.day,
    sections: sections ?? this.sections,
    weeks: weeks ?? this.weeks,
    rawWeeks: weeks == null && sections == null ? rawWeeks : '',
    rawPeriod: sections == null ? rawPeriod : '',
    flag: flag ?? this.flag,
    timeLabel: timeLabel ?? this.timeLabel,
    timeRange: timeRange ?? this.timeRange,
    note: note ?? this.note,
    colorValue: clearColor ? null : colorValue ?? this.colorValue,
    editId: editId ?? this.editId,
    movedFromWeek: movedFromWeek ?? this.movedFromWeek,
    makeupFrom: makeupFrom ?? this.makeupFrom,
  );

  int get startSection =>
      sections.isEmpty ? 0 : sections.reduce((a, b) => a < b ? a : b);

  int get endSection =>
      sections.isEmpty ? 0 : sections.reduce((a, b) => a > b ? a : b);

  String get periodLabel {
    if (sections.isEmpty) return rawPeriod.replaceAll(RegExp(r'[\[\]节]'), '');
    if (startSection == endSection) return '第$startSection节';
    return '第$startSection-$endSection节';
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'teacher': teacher,
    'room': room,
    'day': day,
    'sections': sections,
    'weeks': weeks,
    'rawWeeks': rawWeeks,
    'rawPeriod': rawPeriod,
    'flag': flag,
    'timeLabel': timeLabel,
    'timeRange': timeRange,
    if (note.isNotEmpty) 'note': note,
    if (colorValue != null) 'colorValue': colorValue,
    if (editId.isNotEmpty) 'editId': editId,
    if (movedFromWeek != null) 'movedFromWeek': movedFromWeek,
    if (makeupFrom != null) 'makeupFrom': makeupFrom!.toIso8601String(),
  };

  factory Course.fromJson(Map<String, dynamic> json) => Course(
    name: '${json['name'] ?? ''}',
    teacher: '${json['teacher'] ?? ''}',
    room: '${json['room'] ?? ''}',
    day: (json['day'] as num?)?.toInt() ?? 0,
    sections: _intList(json['sections']),
    weeks: _intList(json['weeks']),
    rawWeeks: '${json['rawWeeks'] ?? ''}',
    rawPeriod: '${json['rawPeriod'] ?? ''}',
    flag: '${json['flag'] ?? ''}',
    timeLabel: '${json['timeLabel'] ?? ''}',
    timeRange: '${json['timeRange'] ?? ''}',
    note: '${json['note'] ?? ''}',
    colorValue: (json['colorValue'] as num?)?.toInt(),
    editId: '${json['editId'] ?? ''}',
    movedFromWeek: (json['movedFromWeek'] as num?)?.toInt(),
    makeupFrom: json['makeupFrom'] == null
        ? null
        : DateTime.tryParse('${json['makeupFrom']}'),
  );

  static List<int> _intList(Object? value) {
    if (value is! List) return const [];
    return value
        .map((item) => item is num ? item.toInt() : int.tryParse('$item'))
        .whereType<int>()
        .toList(growable: false);
  }
}
