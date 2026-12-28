import '../student/aliases.dart';
import '../student/audience_matcher.dart';
import '../student/student_numbers.dart';
import '../student/student_profile.dart';
import 'exam_record.dart';

/// 仅对已成功解析、同一来源的完整结果做差分。空表、附件失败、翻页
/// 未见、解析中断，都不构成删除或取消证据。
List<ExamRecord> mergeExams(
  List<ExamRecord> previous,
  List<ExamRecord> input, {
  required bool complete,
  required DateTime checked,
}) {
  if (input.isEmpty) return previous;
  final incoming = {for (final row in input) row.version: row}.values.toList();
  final sources = incoming.map((e) => articleKey(e.source)).toSet();
  final result = <ExamRecord>[];
  final old = <String, ExamRecord>{};
  for (final e in previous) {
    if (!e.manual && sources.contains(articleKey(e.source))) {
      old[e.id] = e;
    } else {
      result.add(e);
    }
  }
  final byVersion = {for (final e in old.values) e.version: e};
  final unmatched = <ExamRecord>[];
  for (final item in incoming) {
    final exact = byVersion[item.version];
    if (exact != null && old.remove(exact.id) != null) {
      result.add(item.revise({'id': exact.id, 'history': exact.history}));
    } else {
      unmatched.add(item);
    }
  }

  // 首先消除完全一样的行，再对剩余的行做一对一配对。
  // 同专业同课程多考场时，只在两个方向都唯一时认定为同一安排。
  void pair(String Function(ExamRecord item) key) {
    final index = <String, List<ExamRecord>>{};
    final count = <String, int>{};
    for (final e in old.values) {
      (index[key(e)] ??= []).add(e);
    }
    for (final e in unmatched) {
      count.update(key(e), (v) => v + 1, ifAbsent: () => 1);
    }
    unmatched.removeWhere((item) {
      final k = key(item);
      final candidates = index[k] ?? const [];
      if (count[k] != 1 || candidates.length != 1) return false;
      final prior = candidates.single;
      if (!complete &&
          !item.cancelled &&
          prior.family == item.family &&
          (prior.day != item.day || prior.room != item.room)) {
        return false;
      }
      old.remove(prior.id);
      result.add(_changed(prior, item, checked));
      return true;
    });
  }

  pair((e) => '${e.family}/${e.room}');
  pair((e) => '${e.family}/${e.start}/${e.end}');
  pair((e) => e.family);
  result.addAll(unmatched);
  for (final e in old.values) {
    if (!complete || e.missing || e.cancelled) {
      result.add(e);
      continue;
    }
    final pending = e.revise({
      'missing': true,
      'updated': checked.toIso8601String(),
    });
    result.add(_changed(e, pending, checked));
  }
  return result;
}

ExamRecord _changed(ExamRecord before, ExamRecord after, DateTime date) {
  final stamp = date.toIso8601String().split('T').first;
  final seatChanged = before.seat != after.seat ? ' · 个人座位安排有变动' : '';
  return after.revise({
    'id': before.id,
    'history': [
      '$stamp · ${before.description} → ${after.description}$seatChanged',
      ...before.history.take(9),
    ],
  });
}

typedef ProjectionInput = ({
  List<ExamRecord> records,
  List<ExamRecord> manual,
  Map<String, ExamPreference> preferences,
  StudentProfile? profile,
  String account,
  List<int> localKey,
  Set<String> courses,
});

List<PersonalExam> matchExams(ProjectionInput data) {
  final numbers = StudentNumbers(data.localKey);
  final engine = AudienceMatcher(data.profile, data.account, numbers: numbers);
  final actual = data.courses.map(normalizeAudience).toSet();
  final rows = <PersonalExam>[];
  final owner = numbers.token(data.account);
  for (final e in [...data.records, ...data.manual]) {
    final pref = data.preferences[e.id] ?? const ExamPreference();
    final stale = pref.version.isNotEmpty && pref.version != e.version;
    final visible = stale ? e : pref.edit ?? e;
    var match = e.manual
        ? const AudienceMatch(Relevance.related, ['本人手动添加'])
        : engine.match(e.audience, use: e.kind.use, grade: e.grade);
    if (match.state == Relevance.unrelated &&
        !stale &&
        pref.include != true &&
        pref.edit == null) {
      continue;
    }
    final extra = <String>[
      if (actual.contains(normalizeAudience(e.course))) '本人课表有同名课程 ✓',
      if (pref.edit != null && !stale) '使用本人修改的安排',
    ];
    if (extra.isNotEmpty) {
      match = AudienceMatch(
        match.state,
        [...match.reasons, ...extra],
        exactId: match.exactId,
        serialHit: match.serialHit,
        conflict: match.conflict,
      );
    }
    if (e.uncertainty.isNotEmpty) match = match.review(e.uncertainty);
    if (e.missing) match = match.review('新版完整表未列出原安排，未明确取消');
    if (stale) match = match.review('官方内容有变动，请重新核对原决定');
    if (!stale && pref.include == true) {
      match = AudienceMatch(Relevance.related, [
        ...match.reasons,
        '本人已确认纳入 ✓',
      ], exactId: match.exactId);
    }
    if (visible.day == null || visible.time == null) {
      match = match.review('日期或考试时间不明确，不计入日程');
    }
    // 确认了个人资格仍不等于核实了考场，地点只从明确的原表或个人修改中取。
    if (visible.multipleRooms || !visible.roomKnown && !e.manual) {
      match = match.review(
        visible.multipleRooms ? '同一行列出多个考场，需核对本人教室' : '具体考场未确认',
      );
    }
    final seat =
        visible.manual ||
            pref.edit != null && !stale ||
            visible.seatOwner == owner
        ? visible.seat
        : '';
    rows.add(
      PersonalExam(original: e, match: match, preference: pref, seat: seat),
    );
  }
  rows.sort((a, b) {
    final ea = a.record, eb = b.record;
    final order = (ea.day ?? DateTime(9999)).compareTo(
      eb.day ?? DateTime(9999),
    );
    if (order != 0) return order;
    final time = (ea.time?.start ?? 1440).compareTo(eb.time?.start ?? 1440);
    if (time != 0) return time;
    final name = ea.course.compareTo(eb.course);
    return name == 0 ? ea.room.compareTo(eb.room) : name;
  });
  final overlaps = <int, List<String>>{};
  for (var i = 0; i < rows.length; i++) {
    final left = rows[i];
    if (!left.active) continue;
    for (var j = i + 1; j < rows.length; j++) {
      final right = rows[j];
      if (left.record.day != right.record.day ||
          (right.record.start != null &&
              !right.record.start!.isBefore(left.record.end!))) {
        break;
      }
      if (!right.active) continue;
      (overlaps[i] ??= []).add(right.original.id);
      (overlaps[j] ??= []).add(left.original.id);
    }
  }
  for (final entry in overlaps.entries) {
    final item = rows[entry.key];
    rows[entry.key] = PersonalExam(
      original: item.original,
      preference: item.preference,
      match: item.match.review('同时命中多个考场或考试，核实前不自动加入日程'),
      conflicts: entry.value,
      seat: item.seat,
    );
  }
  return rows;
}
