import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../student/aliases.dart';
import '../student/audience_matcher.dart';
import '../student/student_numbers.dart';
import 'exam_time.dart';

String campusDigest(Object value) =>
    sha256.convert(utf8.encode(jsonEncode(value))).toString();

/// 同一文章可能从 777、799 多个栏目链接，站内文章号是同一来源。
String articleKey(String url) =>
    RegExp(r'/c\d+a(\d+)/page\.htm').firstMatch(url)?[1] ?? url;

enum ExamKind {
  normal('正式考试', AudienceUse.exam),
  retake('重修考试', AudienceUse.retake),
  makeup('补考', AudienceUse.makeup),
  deferred('缓考', AudienceUse.deferred);

  const ExamKind(this.label, this.use);
  final String label;
  final AudienceUse use;
}

class ExamRecord {
  ExamRecord({
    required this.course,
    required this.term,
    required this.kind,
    required this.day,
    required this.time,
    required this.room,
    required this.audience,
    required this.source,
    required this.updated,
    this.grade = '',
    this.session = '',
    this.seat = '',
    this.seatOwner = '',
    this.notes = '',
    this.sourceName = '',
    this.fileVersion = '',
    this.manual = false,
    this.cancelled = false,
    this.missing = false,
    this.uncertainty = '',
    this.history = const [],
    this._uid,
  });

  final String course,
      term,
      grade,
      session,
      room,
      seat,
      seatOwner,
      notes,
      source,
      sourceName,
      fileVersion,
      uncertainty;

  /// 已将学号替换为仅本机可匹配的标记。UI 只读取 [audienceLabel]。
  final String audience;
  final ExamKind kind;
  final DateTime? day;
  final TimeRange? time;
  final DateTime updated;
  final bool manual, cancelled, missing;
  final List<String> history;
  final String? _uid;
  DateTime? get start => day == null || time == null
      ? null
      : day!.add(Duration(minutes: time!.start));
  DateTime? get end => day == null || time == null
      ? null
      : day!.add(Duration(minutes: time!.end));
  String get audienceLabel => StudentNumbers.display(audience);
  String get dateLabel => day == null ? '日期待确认' : examDateLabel(day!);
  String get timeLabel => examTimeLabel(time);
  bool get combinedSupplement => uncertainty.contains('补考、缓考合并');
  String get kindLabel => combinedSupplement ? '补考 / 缓考待核对' : kind.label;
  bool get multipleRooms =>
      RegExp(r'\d{2,4}\s*[,，、/；;或]\s*(?:[A-Za-z]\d[-－]?)?\d{2,4}')
          .hasMatch(room);
  bool get roomKnown =>
      room.isNotEmpty &&
      !multipleRooms &&
      !RegExp(r'另[行见]|待定|待确认|未定|具体见|见.*表|另通知|^[-—/无]+$|详见').hasMatch(room);
  String get roomLabel => roomKnown
      ? room
      : room.isEmpty
      ? '考场待确认'
      : '考场待确认 · $room';
  String get description =>
      '$dateLabel $timeLabel · $roomLabel'
      '${notes.isEmpty ? '' : ' · $notes'}${cancelled
          ? ' · 已取消'
          : missing
          ? ' · 新表未列出'
          : ''}';

  // 分组键只用于同一来源新旧版本间找唯一候选，不能直接作为事件键。
  late final String family = campusDigest([
    articleKey(source),
    term,
    kind.name,
    normalizeAudience(course),
    normalizeAudience(audience),
    grade,
    seatOwner,
  ]);
  late final String version = campusDigest([
    family,
    day?.toIso8601String(),
    time?.start,
    time?.end,
    session,
    room,
    seat,
    notes,
    cancelled,
    missing,
    uncertainty,
  ]);
  late final String id = _uid ?? version;

  Map<String, dynamic> toJson() => {
    'id': id,
    'course': course,
    'term': term,
    'kind': kind.name,
    'day': day?.toIso8601String(),
    'start': time?.start,
    'end': time?.end,
    'session': session,
    'room': room,
    'audience': audience,
    'grade': grade,
    'seat': seat,
    'seatOwner': seatOwner,
    'notes': notes,
    'url': source,
    'sourceName': sourceName,
    'updated': updated.toIso8601String(),
    'fileVersion': fileVersion,
    'manual': manual,
    'cancelled': cancelled,
    'missing': missing,
    'uncertainty': uncertainty,
    'history': history,
  };

  factory ExamRecord.fromJson(Map<String, dynamic> j) => ExamRecord(
    uid: j['id'],
    course: j['course'],
    term: j['term'],
    kind: ExamKind.values.byName(j['kind']),
    day: DateTime.tryParse(j['day'] ?? ''),
    time: j['start'] == null
        ? null
        : (start: j['start'] as int, end: j['end'] as int),
    session: j['session'] ?? '',
    room: j['room'],
    audience: j['audience'],
    grade: j['grade'] ?? '',
    seat: j['seat'] ?? '',
    seatOwner: j['seatOwner'] ?? '',
    notes: j['notes'] ?? '',
    source: j['url'],
    sourceName: j['sourceName'] ?? '',
    updated: DateTime.parse(j['updated']),
    fileVersion: j['fileVersion'] ?? '',
    manual: j['manual'] == true,
    cancelled: j['cancelled'] == true,
    missing: j['missing'] == true,
    uncertainty: j['uncertainty'] ?? '',
    history: (j['history'] as List? ?? []).cast<String>(),
  );

  ExamRecord revise(Map<String, dynamic> fields) =>
      ExamRecord.fromJson({...toJson(), ...fields});
}

/// 个人操作与官网行分开保存。纳入、排除、隐藏绑定该行内容版本。
class ExamPreference {
  const ExamPreference({
    this.version = '',
    this.include,
    this.hidden = false,
    this.minutes,
    this.edit,
  });
  final String version;
  final bool? include;
  final bool hidden;
  final int? minutes;
  final ExamRecord? edit;
  Map<String, dynamic> toJson() => {
    'version': version,
    'include': include,
    'hidden': hidden,
    'minutes': minutes,
    'edit': edit?.toJson(),
  };
  factory ExamPreference.fromJson(Map<String, dynamic> j) => ExamPreference(
    version: j['version'],
    include: j['include'],
    hidden: j['hidden'] == true,
    minutes: j['minutes'],
    edit: j['edit'] == null ? null : ExamRecord.fromJson(j['edit']),
  );
  ExamPreference update(Map<String, dynamic> fields) =>
      ExamPreference.fromJson({...toJson(), ...fields});
}

class PersonalExam {
  PersonalExam({
    required this.original,
    required this.match,
    required this.preference,
    this.conflicts = const [],
    this.seat = '',
  });
  final ExamRecord original;
  final AudienceMatch match;
  final ExamPreference preference;
  final List<String> conflicts;
  final String seat;
  bool get stale =>
      preference.version.isNotEmpty && preference.version != original.version;
  bool get hidden =>
      !stale && (preference.hidden || preference.include == false);
  ExamRecord get record => stale ? original : preference.edit ?? original;
  bool get active =>
      match.state == Relevance.related &&
      !hidden &&
      !original.cancelled &&
      conflicts.isEmpty &&
      record.start != null &&
      record.end != null;

  /// 用户已经明确选择纳入，且官方行版本没有变化。
  bool get confirmed => !stale && preference.include == true;

  /// 仍需处理的信息问题：匹配依据、冲突或无法确定的时间考场。
  /// 用户确认纳入后可以移出“待核对”，但这里仍保留提醒，避免静默丢考。
  bool get unresolved =>
      !hidden &&
      !original.cancelled &&
      (match.state == Relevance.review || conflicts.isNotEmpty);

  /// “待核对”队列只包含尚未明确决定、或官方内容已变化的条目。
  bool get needsReview => unresolved && !confirmed;
}
