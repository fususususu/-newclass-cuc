import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';

import '../../core/models/schedule_data.dart';
import '../../core/schedule/schedule_lessons.dart';
import '../../core/schedule/schedule_statistics.dart' show SchoolTerm;

// Compare civil dates, not elapsed local hours (a DST transition can change
// the duration between two midnights). The wire format never contains a zone.
int _days(DateTime date, DateTime start) => DateTime.utc(
  date.year,
  date.month,
  date.day,
).difference(DateTime.utc(start.year, start.month, start.day)).inDays;
DateTime dayPlus(DateTime d, int offset) =>
    DateTime(d.year, d.month, d.day + offset);
String _date(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';
String _two(int v) => '$v'.padLeft(2, '0');
String friendClock(int v) => '${_two(v ~/ 60)}:${_two(v % 60)}';

class FriendPrivacy {
  const FriendPrivacy({
    this.title = true,
    this.room = false,
    this.teacher = false,
  });
  final bool title, room, teacher;
}

/// A dated, read-only copy. No Course, raw portal fields, user identifiers,
/// private notes, or editor metadata are ever serialized.
class FriendMeeting {
  const FriendMeeting._(
    this.offset,
    this.first,
    this.last,
    this.time,
    this.title,
    this.room,
    this.teacher,
  );
  final int offset, first, last;
  final LessonTime? time;
  final String title, room, teacher;

  String get period => first == 0
      ? '节次未知'
      : first == last
      ? '第 $first 节'
      : '第 $first–$last 节';

  List<Object?> _toRow() => [
    offset,
    first,
    last,
    time?.start,
    time?.end,
    title,
    room,
    teacher,
  ];

  static FriendMeeting _read(Object? row, int days) {
    if (row case [
      int day,
      int first,
      int last,
      final start,
      final end,
      String title,
      String room,
      String teacher,
    ]) {
      if (day < 0 ||
          day >= days ||
          first < 0 ||
          first > last ||
          last > 64 ||
          (first == 0 && last != 0) ||
          ![title, room, teacher].every(_validText)) {
        throw _invalid;
      }
      final time = switch ((start, end)) {
        (null, null) => null,
        (int a, int b) when a >= 0 && b <= 1440 && a < b => (start: a, end: b),
        _ => throw _invalid,
      };
      return FriendMeeting._(day, first, last, time, title, room, teacher);
    }
    throw _invalid;
  }
}

const _invalid = FormatException('好友课表损坏或格式不支持，请重新导出');
bool _validText(String s) =>
    s.length <= 200 &&
    !RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]').hasMatch(s);

class FriendPlan {
  FriendPlan._(this.start, this.days, List<FriendMeeting> rows)
    : meetings = List.unmodifiable(rows);
  final DateTime start;
  final int days;
  final List<FriendMeeting> meetings;
  DateTime get end => dayPlus(start, days - 1);
  bool covers(DateTime date) =>
      _days(date, start) >= 0 && _days(date, start) < days;
  List<FriendMeeting> on(DateTime date) {
    final day = _days(date, start);
    return meetings.where((e) => e.offset == day).toList();
  }

  factory FriendPlan.fromSchedule(
    ScheduleData data,
    DateTime weekOne, {
    FriendPrivacy privacy = const FriendPrivacy(),
    SchoolTerm? official,
  }) {
    final start = dayPlus(weekOne, 1 - weekOne.weekday);
    final explicit = data.courses.expand((c) => c.weeks).fold(0, math.max);
    final weeks = math.max(official?.weeks ?? data.maxWeek, explicit);
    if (weeks < 1 || weeks > 54 || start.year < 1900 || start.year > 2200) {
      throw _invalid;
    }
    final recurring = official != null && _days(official.start, start) == 0
        ? _days(official.end, start) + 1
        : (official?.weeks ?? weeks) * 7;
    var days = recurring;
    final rows = <FriendMeeting>[];
    for (var week = 1; week <= weeks; week++) {
      for (final lesson in weekLessons(data, week, recurringDays: recurring)) {
        final c = lesson.course;
        if (c.flag.startsWith('停')) continue;
        final offset = (week - 1) * 7 + c.day - 1;
        days = math.max(days, offset + 1);
        final time = switch ((lesson.start, lesson.end)) {
          (int a, int b) when a < b => (start: a, end: b),
          _ => null,
        };
        rows.add(
          FriendMeeting._(
            offset,
            c.startSection,
            c.endSection,
            time,
            privacy.title ? c.name : '',
            privacy.room ? c.room : '',
            privacy.teacher ? c.teacher : '',
          ),
        );
      }
      // weekLessons omits entries without usable sections. Preserve these as
      // blockers so a missing portal field cannot create false availability.
      for (final c in data.coursesFor(week: week)) {
        if (c.sections.any((s) => s > 0) ||
            lessonCancelled(c) ||
            c.day < 1 ||
            c.day > 7) {
          continue;
        }
        final offset = (week - 1) * 7 + c.day - 1;
        if (c.weeks.isEmpty && offset >= recurring) continue;
        days = math.max(days, offset + 1);
        rows.add(
          FriendMeeting._(
            offset,
            0,
            0,
            lessonTime(c.timeRange),
            privacy.title ? c.name : '',
            privacy.room ? c.room : '',
            privacy.teacher ? c.teacher : '',
          ),
        );
      }
    }
    if (days < 1 || days > 378) throw _invalid;
    return FriendPlan._(start, days, rows);
  }

  static const _tag = 'newclass-friends-1';
  static const maxBytes = 256 * 1024;
  // The digest detects accidental damage. It does not authenticate the sender.
  static String _digest(List<Object?> body) =>
      sha256.convert(utf8.encode(jsonEncode(body))).toString();

  String encode() {
    if (meetings.length > 4096) throw const FormatException('课表过大，无法分享');
    final body = [
      _tag,
      _date(start),
      days,
      [for (final e in meetings) e._toRow()],
    ];
    final text = jsonEncode([...body, _digest(body)]);
    if (utf8.encode(text).length > maxBytes) {
      throw const FormatException('课表过大，请减少分享字段');
    }
    // The reader and writer enforce identical limits before sharing.
    FriendPlan.decode(text);
    return text;
  }

  static FriendPlan decode(String raw) {
    if (raw.length > maxBytes || utf8.encode(raw).length > maxBytes) {
      throw _invalid;
    }
    final Object? data;
    try {
      data = jsonDecode(raw);
    } on FormatException {
      throw _invalid;
    }
    if (data case [_tag, String date, int days, List rows, String digest]) {
      final start = DateTime.tryParse(date);
      if (date.length != 10 ||
          start == null ||
          start.year < 1900 ||
          start.year > 2200 ||
          start.weekday != DateTime.monday ||
          _date(start) != date ||
          days < 1 ||
          days > 378 ||
          rows.length > 4096) {
        throw _invalid;
      }
      final items = [for (final row in rows) FriendMeeting._read(row, days)];
      if (digest != _digest([_tag, date, days, rows])) throw _invalid;
      return FriendPlan._(start, days, items);
    }
    throw _invalid;
  }
}

enum FreeStatus { known, outsideTerm, unknownTime, noParticipants }

typedef CommonFree = ({FreeStatus status, List<LessonTime> windows});

/// Subtract the union of all dated [start,end) lessons from the requested day.
/// Never extrapolate a friend's first or last timetable week across a holiday.
CommonFree commonFree(
  Iterable<FriendPlan> plans,
  DateTime date, {
  int from = 480,
  int until = 1320,
  int minimum = 30,
}) {
  if (from < 0 || until > 1440 || from >= until || minimum <= 0) {
    throw ArgumentError('无效时间范围');
  }
  if (plans.isEmpty) {
    return (status: FreeStatus.noParticipants, windows: const []);
  }
  if (plans.any((p) => !p.covers(date))) {
    return (status: FreeStatus.outsideTerm, windows: const []);
  }
  final busy = <LessonTime>[];
  for (final p in plans) {
    for (final e in p.on(date)) {
      final time = e.time;
      if (time == null) {
        return (status: FreeStatus.unknownTime, windows: const []);
      }
      if (time.end > from && time.start < until) busy.add(time);
    }
  }
  busy.sort((a, b) => a.start.compareTo(b.start));
  var cursor = from;
  final free = <LessonTime>[];
  for (final block in busy) {
    if (block.start - cursor >= minimum) {
      free.add((start: cursor, end: block.start));
    }
    cursor = math.max(cursor, block.end);
  }
  if (until - cursor >= minimum) free.add((start: cursor, end: until));
  return (status: FreeStatus.known, windows: free);
}
