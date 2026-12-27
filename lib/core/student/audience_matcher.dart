import 'aliases.dart';
import 'student_numbers.dart';
import 'student_profile.dart';

enum Relevance {
  related('确定相关'),
  review('待核对'),
  unrelated('确定不相关');

  const Relevance(this.label);
  final String label;
}

class AudienceMatch {
  const AudienceMatch(
    this.state,
    this.reasons, {
    this.exactId = false,
    this.serialHit = false,
    this.conflict = false,
  });
  final Relevance state;
  final List<String> reasons;
  final bool exactId;
  final bool serialHit;
  final bool conflict;

  AudienceMatch review(String why) => AudienceMatch(
    Relevance.review,
    [...reasons, why],
    exactId: exactId,
    serialHit: serialHit,
    conflict: conflict,
  );
}

enum AudienceUse { notice, exam, retake, makeup, deferred }

final _names = [...facultyTerms.keys, ...majorTerms.keys]
  ..sort((a, b) => b.length.compareTo(a.length));
final _subject = RegExp(_names.map(RegExp.escape).join('|'));
final _transfer = RegExp('专升本|专本|升本');
final _regular = RegExp('普通本科|普本');
final _inclusive = RegExp(
  r'普通本科(?:生)?(?:及|和|与|、|,|/|暨)专升本(?:学生|生)?|含专升本|含升本|含专本',
);
final _all = RegExp(
  '全体在校(?:学生|生)|在校(?:学生|生)|全院(?:学生|师生)|全校(?:学生|师生)|全体(?:学生|师生)|全校|全院',
);
final _identity = RegExp('体育保健班|体育保健课|保健班');
final _restricted = RegExp(
  '部分|名单另|名单见|另行|剩余|其余|前[0-9]+|后[0-9]+|见附件|转专业|复学|降级|名单内|具体见|另见',
);
final _yearStart = RegExp(
  r'^(?:20)?([12]\d)(?:-(?:20)?([12]\d))?(?:年?级|届|年入学)',
);
final _yearOnly = RegExp(r'^(?:20)?([12]\d)(?!\d)');
final _years = RegExp(r'^((?:(?:20)?[12]\d,)+(?:20)?[12]\d)级');
final _classPattern = RegExp(r'(?:第)?(\d{1,2}(?:,\d{1,2})*)班');
final _numGroup = RegExp(r'(?<!\d)(\d{1,3})(?:-(\d{1,3}))?(?:号)?(?!\d)');
final _negativeEnd = RegExp(r'(.+?)(?:除外|不参加|无需参加|不需参加|不在内)$');
final _negativeStart = RegExp(r'^(?:不含|不包括|排除|除去|除)(.+?)(?:之外|以外|外)?$');
final _ambiguousNouns = RegExp('本科生|本科学生|本科全体');
final _ineligible = RegExp('教职工|在职教师|仅教师|全体教师|仅限教师');
final _label = RegExp(
  r'^(?:(?:面向对象|通知对象|适用对象|考试对象|考试年级|参加对象|参加考试学生|活动对象|报名对象|选课对象|对象|面向|仅限|限于|限)[:]?)+',
);

/// 纯 Dart。调用方只传对象字段和表头上下文，不对全文做关键词打分。
class AudienceMatcher {
  AudienceMatcher(this.student, String account, {StudentNumbers? numbers})
    : _account = account.trim(),
      _serial = StudentProfile.serial(account),
      _ownToken = numbers != null && account.trim().isNotEmpty
          ? numbers.token(account)
          : null;
  final StudentProfile? student;
  final String _account;
  final String? _serial;
  final String? _ownToken;

  AudienceMatch match(
    String raw, {
    AudienceUse use = AudienceUse.notice,
    String grade = '',
    bool personalEvidence = false,
    String exclusions = '',
  }) {
    if (raw.length > 24000) {
      return const AudienceMatch(Relevance.review, ['对象字段过长，需核对原表']);
    }
    final excluded = normalizeAudience(
      StudentNumbers.forMatching(exclusions, _account, _ownToken),
    );
    var uncertainExclusion = false;
    for (final part in _split(excluded)) {
      final decision = _group(
        part,
        years: _grade(part).years,
        trainingFromColumn: '',
        use: use,
        exclusion: true,
      );
      if (decision.state == Relevance.related) {
        return AudienceMatch(Relevance.unrelated, [
          '命中整则公告的排除条件',
          ...decision.reasons,
        ]);
      }
      if (decision.state == Relevance.review) uncertainExclusion = true;
    }
    final line =
        normalizeAudience(StudentNumbers.forMatching(raw, _account, _ownToken))
            .replaceFirst(_label, '')
            .replaceFirst(RegExp(r'^学生(?=\d{2})'), '')
            .replaceAll(_inclusive, '两类均含');
    final column = normalizeAudience(grade);
    final matches = <AudienceMatch>[];
    for (final clause in line.split(RegExp('[;。]'))) {
      final groups = _split(clause);
      final explicit = groups
          .map(_grade)
          .where((v) => v.years.isNotEmpty)
          .toList();
      final common =
          explicit.length == 1 && _grade(groups.first).years.isNotEmpty
          ? explicit.first.years
          : const <int>{};
      for (final group in groups) {
        final own = _grade(group);
        final inherited =
            own.years.isEmpty && _subject.hasMatch(group) && common.isNotEmpty;
        final contextGrade = _grade(column);
        final years = own.years.isNotEmpty
            ? own.years
            : inherited
            ? common
            : contextGrade.years;
        final mixed =
            explicit.length > 1 &&
            own.years.isEmpty &&
            _subject.hasMatch(group);
        final item = _group(
          group,
          years: years,
          trainingFromColumn: column,
          use: use,
          ambiguousInheritance:
              mixed ||
              (groups.length > 1 &&
                  years.isEmpty &&
                  _subject.hasMatch(group) &&
                  use == AudienceUse.exam),
        );
        final conflict=use==AudienceUse.exam && own.years.isNotEmpty &&
            contextGrade.years.isNotEmpty && own.years.intersection(contextGrade.years).isEmpty;
        matches.add(conflict && (item.state!=Relevance.unrelated || contextGrade.years.contains(student?.year))
            ?item.review('年级列与该对象年级不一致，请核实'):item);
      }
    }
    if (matches.isEmpty) {
      return const AudienceMatch(Relevance.review, ['未提供明确适用对象']);
    }
    final result =
        matches
            .where((e) => e.exactId && e.state != Relevance.unrelated)
            .firstOrNull ??
        matches.where((e) => e.state == Relevance.related).firstOrNull ??
        matches.where((e) => e.state == Relevance.review).firstOrNull ??
        matches.first;
    if (result.state == Relevance.related && uncertainExclusion) {
      return result.review('需核对公告排除项');
    }
    if (result.state == Relevance.related &&
        !personalEvidence &&
        !result.exactId) {
      if (use == AudienceUse.makeup || use == AudienceUse.deferred) {
        return result.review('范围符合，仍需本人确认补考或缓考资格');
      }
      if (use == AudienceUse.retake && !result.serialHit) {
        return result.review('未列本人重修学号或明确号段');
      }
    }
    return result;
  }

  /// 顿号可分隔多个对象，也可分隔同一对象内的班号、名单、号段。
  List<String> _split(String clause) {
    final result = <String>[];
    final source = clause;
    var depth = 0, start = 0;
    for (var i = 0; i < source.length; i++) {
      final term = _subject.matchAsPrefix(source, i);
      if (term != null) {
        i = term.end - 1;
        continue;
      }
      final c = source[i];
      if (c == '(') {
        depth++;
        continue;
      }
      if (c == ')') {
        if (depth > 0) depth--;
        continue;
      }
      if (depth > 0 || !const {',', '及', '和', '与', '+', '/', '&'}.contains(c)) {
        continue;
      }
      final after = source.substring(i + 1);
      final before = source.substring(start, i);
      if (before.isEmpty || after.isEmpty) continue;
      if (RegExp(r'^(?:[12]\d|20[12]\d)(?:,(?:[12]\d|20[12]\d))*$')
              .hasMatch(before) &&
          RegExp(r'^(?:(?:20)?[12]\d,)*(?:20)?[12]\d级').hasMatch(after)) {
        continue;
      }
      final named =
          _subject.matchAsPrefix(after) != null ||
          RegExp(r'^[一-龥]{2,14}专业(?:,|$)').hasMatch(after) ||
          _grade(after).years.isNotEmpty ||
          _all.matchAsPrefix(after) != null ||
          _identity.matchAsPrefix(after) != null ||
          _regular.matchAsPrefix(after) != null ||
          _transfer.matchAsPrefix(after) != null;
      final extraId =
          after.startsWith('【') && RegExp(r'\d+-\d+号?').hasMatch(before);
      if (!named && !extraId) continue;
      if (RegExp(r'^(?:(?:20)?[12]\d)(?:级)?$').hasMatch(before) &&
          _subject.matchAsPrefix(after) != null) {
        continue;
      }
      result.add(before);
      start = i + 1;
    }
    if (start < source.length) result.add(source.substring(start));
    return result;
  }

  ({Set<int> years, String rest}) _grade(String source) {
    final s = source.replaceFirst(_label, '');
    final list = _years.firstMatch(s);
    if (list != null) {
      return (
        years: {
          for (final item in list[1]!.split(',')) 2000 + int.parse(item) % 100,
        },
        rest: s.substring(list.end),
      );
    }
    final year = _yearStart.firstMatch(s);
    if (year != null && !year[0]!.endsWith('届')) {
      final a = 2000 + int.parse(year[1]!);
      final b = year[2] == null ? a : 2000 + int.parse(year[2]!);
      if (a <= b && b - a <= 9) {
        return (
          years: {for (var i = a; i <= b; i++) i},
          rest: s.substring(year.end),
        );
      }
    }
    final short = _yearOnly.firstMatch(s);
    if (short != null) {
      final rest = s.substring(short.end);
      if (_subject.matchAsPrefix(rest) != null ||
          _transfer.matchAsPrefix(rest) != null ||
          _regular.matchAsPrefix(rest) != null ||
          _identity.matchAsPrefix(rest) != null) {
        return (years: {2000 + int.parse(short[1]!)}, rest: rest);
      }
    }
    return (years: <int>{}, rest: s);
  }

  AudienceMatch _group(
    String original, {
    required Set<int> years,
    required String trainingFromColumn,
    required AudienceUse use,
    bool ambiguousInheritance = false,
    bool exclusion = false,
  }) {
    final profile = student;
    final reasons = <String>[];
    var unknown = ambiguousInheritance;
    if (ambiguousInheritance) reasons.add('分组年级归属不明确');
    var failed = false;
    var restricted = false;
    var serialHit = false;
    var scoped = false;
    var hardConflict = false;
    void require(bool? yes, String what) {
      if (yes == null) {
        unknown = true;
        reasons.add('$what · 未确认');
      } else if (yes) {
        reasons.add('$what ✓');
      } else {
        failed = true;
        reasons.add('$what ×');
      }
    }

    String s = original.replaceFirst(_label, '');
    final excludes = <String>[];
    if (!exclusion) {
      s = s.replaceAllMapped(RegExp(r'\(([^()]*)\)'), (m) {
        final part = m[1]!;
        final neg =
            _negativeStart.firstMatch(part) ?? _negativeEnd.firstMatch(part);
        if (neg == null) return m[0]!;
        excludes.add(neg[1]!);
        return '';
      });
      final tail = RegExp(r'^(.*?)(?:,?)(?:不含|不包括|排除|除去|除)(.+?)(?:之外|以外|外)?$')
          .firstMatch(s);
      if (tail != null) {
        excludes.add(tail[2]!);
        s = tail[1]!;
      } else {
        final neg = _negativeEnd.firstMatch(s);
        if (neg != null) {
          final pair = RegExp(r'^(.*?)(\d{1,3}(?:-\d{1,3})?号)$')
              .firstMatch(neg[1]!);
          if (pair != null && pair[1]!.isNotEmpty) {
            excludes.add(pair[2]!);
            s = pair[1]!;
          } else {
            excludes.add(neg[1]!);
            s = '';
          }
        }
      }
    }
    if (excludes.isNotEmpty) {
      var uncertain = false;
      for (final e in excludes) {
        for (final part in _split(e)) {
          final check = _group(
            part,
            years: _grade(part).years,
            trainingFromColumn: '',
            use: use,
            exclusion: true,
          );
          if (check.state == Relevance.related) {
            return AudienceMatch(Relevance.unrelated, [
              '命中排除条件',
              ...check.reasons,
            ]);
          }
          if (check.state == Relevance.review) uncertain = true;
        }
      }
      if (uncertain) {
        unknown = true;
        reasons.add('排除条件需核对');
      }
      if (s.isEmpty) {
        return AudienceMatch(Relevance.review, [...reasons, '只给出排除项，缺少适用范围']);
      }
    }
    final exact = s.contains('【本人】');
    final others = s.contains('【他人】');
    final unverified = s.contains('【未核】');
    s = s.replaceAll(RegExp('【(?:他人|本人|未核)】'), '');
    if (exact) {
      scoped = true;
      reasons.add('名单中完整学号一致 ✓');
    } else if (unverified || (others && _account.isEmpty)) {
      return const AudienceMatch(Relevance.review, ['名单需要本人学号核对']);
    }
    if (years.isNotEmpty) {
      scoped = true;
      require(
        profile == null ? null : years.contains(profile.year),
        '${years.join('、')}级',
      );
      s = _grade(s).rest;
    }
    if (_ineligible.hasMatch(s)) require(false, '教师或教职工专属');
    if (excludes.any(_transfer.hasMatch)) {
      // “在校本科生（专升本除外）”有明确培养类型限制。
      s = s.replaceAll('在校本科生', '在校生').replaceAll('本科生', '学生');
    }
    final school = _all.hasMatch(s);
    if (school) {
      scoped = true;
      final inSchool = s.contains('在校');
      require(inSchool ? profile?.enrolled : true, inSchool ? '在校学生' : '全校学生');
      s = s.replaceAll(_all, '');
    }

    final both = s.contains('两类均含');
    if (both) {
      scoped = true;
      s = s.replaceAll('两类均含', '');
    }
    final transfer = _transfer.hasMatch(s);
    final regular = _regular.hasMatch(s);
    s = s.replaceAll(_transfer, '').replaceAll(_regular, '');
    if (_identity.hasMatch(s)) {
      scoped = true;
      require(profile?.sportsHealth, '体育保健班');
      s = s.replaceAll(_identity, '');
    }
    s = s.replaceAll('()', '').replaceFirst(RegExp(r'^[,:]+'), '');
    // 院系和专业只能是完整词，避免将“国际商务英语”分解成两种专业。
    String? department, major;
    final first = _subject.matchAsPrefix(s);
    if (first != null && facultyTerms.containsKey(first[0])) {
      department = facultyTerms[first[0]];
      s = s.substring(first.end).replaceFirst(RegExp(r'^(?:的|所属|,)+'), '');
    }
    final next = _subject.matchAsPrefix(s);
    if (next != null && majorTerms.containsKey(next[0])) {
      major = majorTerms[next[0]];
      s = s.substring(next.end);
      if (s.startsWith('专业')) s = s.substring(2);
    }
    s = s.replaceAll(RegExp(r'[():，]'), '');
    if (department != null) {
      scoped = true;
      require(
        profile == null ? null : profile.department == department,
        department,
      );
    }
    if (major != null) {
      scoped = true;
      require(profile == null ? null : profile.major == major, major);
    }
    final fromColumn = _transfer.hasMatch(trainingFromColumn);
    final implied =
        !exclusion &&
        !school &&
        use != AudienceUse.notice &&
        major != null &&
        years.isNotEmpty;
    if (!both && (transfer || regular || fromColumn || implied)) {
      scoped = true;
      if (transfer && regular || regular && fromColumn) {
        unknown = true;
        hardConflict = true;
        reasons.add('培养类型标注冲突');
      } else {
        final type = transfer || fromColumn
            ? Training.transfer
            : Training.regular;
        require(profile == null ? null : profile.training == type, type.label);
      }
    }
    if (!both && _ambiguousNouns.hasMatch(s)) {
      unknown = true;
      reasons.add('“本科生”的培养类型范围不明确');
    }
    final cls = _classPattern.firstMatch(s);
    if (cls != null) {
      final choices = cls[1]!.split(',').map(int.parse).toSet();
      require(
        profile?.classNo == null ? null : choices.contains(profile!.classNo),
        '${choices.join('、')}班',
      );
      if (major == null && !exclusion && !exact) {
        unknown = true;
        reasons.add('班级缺少专业');
      }
      s = s.replaceRange(cls.start, cls.end, '');
    }
    final count = RegExp(r'\d+人').hasMatch(s);
    restricted = _restricted.hasMatch(s);
    s = s
        .replaceAll(RegExp(r'共?\d+人'), '')
        .replaceAll(
          RegExp(
            r'(?:第)?\d+考场|(?:考场|座位|座号|考室|教室|场次|试室)(?:号)?[:#]?[A-Za-z]*\d+(?:-\d+)?号?',
          ),
          '',
        )
        .replaceAll(
          RegExp(
            r'(?:\d{4}年)?\d{1,2}月\d{1,2}[日号]|\d+:\d+(?:-\d+:\d+)?|\d{4}-\d{1,2}-\d{1,2}',
          ),
          '',
        )
        .replaceAll(
          RegExp(
            '学号(?:序号|末三位|尾号)?|尾号|序号|名单|在读|全体|所有|以下|同学|学生|考生|仅限|参加考试|人员|为|共计|合计',
          ),
          '',
        )
        .replaceAll(RegExp(r'[,。]+$'), '')
        .replaceFirst(RegExp('^,+'), '');
    if (others && !exact && !(s.contains('-') || s.contains('号'))) {
      return const AudienceMatch(Relevance.unrelated, ['完整学号不在名单中']);
    }
    final ranges = <({int lo, int hi})>[];
    final validNumbers = RegExp(
      r'^(?:\d{1,3}(?:-\d{1,3})?号?,)*\d{1,3}(?:-\d{1,3})?号?$',
    );
    if (!restricted &&
        validNumbers.hasMatch(s) &&
        (s.contains('号') ||
            s.contains('-') ||
            original.contains('学号') ||
            exclusion)) {
      for (final m in _numGroup.allMatches(s)) {
        final a = int.parse(m[1]!);
        final b = int.parse(m[2] ?? m[1]!);
        if (b < a) {
          unknown = true;
          reasons.add('号段起止顺序异常');
          continue;
        }
        ranges.add((lo: a, hi: b));
      }
      s = '';
    }
    if (ranges.isNotEmpty) {
      if (!exclusion && !exact && (major == null || years.isEmpty)) {
        unknown = true;
        reasons.add('号段缺少年级或专业');
      }
      final n = int.tryParse(_serial ?? '');
      final hit = ranges
          .where((r) => n != null && r.lo <= n && n <= r.hi)
          .firstOrNull;
      serialHit = hit != null;
      require(
        n == null ? null : serialHit,
        hit == null
            ? '尾号应在指定号段内'
            : hit.lo == hit.hi
            ? '尾号$_serial'
            : '尾号$_serial 位于 ${hit.lo}–${hit.hi}',
      );
    }
    if (!exact &&
        (restricted ||
            count && ranges.isEmpty && cls == null ||
            s.isNotEmpty ||
            (!scoped && !(exclusion && (ranges.isNotEmpty || cls != null))))) {
      unknown = true;
      reasons.add(restricted || count ? '仅列部分人员或人数，需查名单' : '适用范围不完整或存在未识别条件');
    }
    if (exact && failed) {
      return AudienceMatch(
        Relevance.review,
        [...reasons, '完整学号与画像或号段冲突，请核实'],
        exactId: true,
        conflict: true,
      );
    }
    return AudienceMatch(
      failed
          ? Relevance.unrelated
          : unknown
          ? Relevance.review
          : Relevance.related,
      reasons,
      exactId: exact,
      serialHit: serialHit,
      conflict: hardConflict,
    );
  }
}
