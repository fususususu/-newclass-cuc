import '../../core/exams/academic_data.dart';
import '../../core/exams/exam_record.dart';
import '../../core/exams/exam_time.dart';
import '../../core/student/aliases.dart';
import '../../core/student/audience_matcher.dart';
import '../../core/student/student_numbers.dart';
import '../../core/student/student_profile.dart';
import 'notices.dart';

enum NoticeCategory {
  exam('考试'),
  change('调课'),
  selection('选课'),
  competition('竞赛'),
  certification('证书报名'),
  aid('奖助学金'),
  activity('校园活动'),
  other('其他');

  const NoticeCategory(this.label);
  final String label;
}

NoticeCategory categoryOf(String title) {
  if (RegExp('调课|停课|补课|上课时间调整|课程调整|教学安排调整|课表调整').hasMatch(title)) {
    return NoticeCategory.change;
  }
  if (RegExp('选课|选修课|退选|补选').hasMatch(title)) return NoticeCategory.selection;
  if (RegExp('奖学金|助学|奖助|资助|困难学生|励志奖').hasMatch(title)) {
    return NoticeCategory.aid;
  }
  if (RegExp('竞赛|大赛|比赛|挑战杯|创新创业项目').hasMatch(title)) {
    return NoticeCategory.competition;
  }
  if (RegExp('资格证|四六级|四、六级|等级考试|普通话|证书|CET|考证').hasMatch(title)) {
    return NoticeCategory.certification;
  }
  if (RegExp('考试|考表|补考|缓考|考场|重修|期末考').hasMatch(title)) {
    return NoticeCategory.exam;
  }
  if (RegExp('活动|讲座|论坛|志愿服务|文化节|社团|征集|展览').hasMatch(title)) {
    return NoticeCategory.activity;
  }
  return NoticeCategory.other;
}

enum WindowRole {
  personal('学生个人'),
  department('院系报送'),
  activity('活动时间'),
  unknown('对象待确认');

  const WindowRole(this.label);
  final String label;
}

class NoticeWindow {
  const NoticeWindow({
    required this.role,
    required this.text,
    this.round = '',
    this.start,
    this.end,
    this.startHasTime = false,
    this.endHasTime = false,
  });
  final WindowRole role;
  final String round, text;
  final DateTime? start, end;
  final bool startHasTime, endHasTime;
  DateTime? get personalDeadline =>
      role == WindowRole.personal && endHasTime ? end : null;
  Map<String, dynamic> toJson() => {
    'role': role.name,
    'text': text,
    'round': round,
    'start': start?.toIso8601String(),
    'end': end?.toIso8601String(),
    'startTime': startHasTime,
    'endTime': endHasTime,
  };
  factory NoticeWindow.fromJson(Map<String, dynamic> j) => NoticeWindow(
    role: WindowRole.values.byName(j['role']),
    text: j['text'],
    round: j['round'],
    start: DateTime.tryParse(j['start'] ?? ''),
    end: DateTime.tryParse(j['end'] ?? ''),
    startHasTime: j['startTime'] == true,
    endHasTime: j['endTime'] == true,
  );
}

class OfficialChange {
  const OfficialChange(this.course, this.start, this.end, this.room);
  final String course, room;
  final DateTime start, end;
  Map<String, dynamic> toJson() => {
    'course': course,
    'room': room,
    'start': start.toIso8601String(),
    'end': end.toIso8601String(),
  };
  factory OfficialChange.fromJson(Map<String, dynamic> j) => OfficialChange(
    j['course'],
    DateTime.parse(j['start']),
    DateTime.parse(j['end']),
    j['room'],
  );
}

class NoticeInfo {
  const NoticeInfo({
    required this.item,
    required this.version,
    required this.category,
    required this.target,
    required this.exclusions,
    required this.windows,
    required this.body,
    required this.checked,
    this.change,
    this.semester = '',
  });
  final NoticeItem item;
  final String version, target, exclusions, semester;
  final DateTime checked;
  final NoticeCategory category;
  final List<NoticeWindow> windows;
  final OfficialChange? change;
  final NoticeBody body;
  String get targetLabel =>
      target.isEmpty ? '原文未指明，需核对' : StudentNumbers.display(target);
  Map<String, dynamic> toJson() => {
    'item': item.toJson(),
    'version': version,
    'category': category.name,
    'target': target,
    'exclusions': exclusions,
    'windows': windows.map((w) => w.toJson()).toList(),
    'paragraphs': body.paragraphs,
    'images': body.images,
    'attachments': body.attachments,
    'links': body.links,
    'checked': checked.toIso8601String(),
    'change': change?.toJson(),
    'term': semester,
  };
  factory NoticeInfo.fromJson(Map<String, dynamic> j) => NoticeInfo(
    item: NoticeItem.fromJson(j['item']),
    version: j['version'],
    category: NoticeCategory.values.byName(j['category']),
    target: j['target'],
    exclusions: j['exclusions'],
    windows: (j['windows'] as List)
        .map((e) => NoticeWindow.fromJson(e))
        .toList(),
    body: NoticeBody(
      paragraphs: (j['paragraphs'] as List).cast<String>(),
      images: (j['images'] as List).cast<String>(),
      attachments: (j['attachments'] as Map).cast<String, String>(),
      links: (j['links'] as Map).cast<String, String>(),
    ),
    checked: DateTime.parse(j['checked']),
    change: j['change'] == null ? null : OfficialChange.fromJson(j['change']),
    semester: j['term'] ?? '',
  );
}

class PersonalNotice {
  const PersonalNotice(this.info, this.match, this.decision, this.onSchedule);
  final NoticeInfo info;
  final AudienceMatch match;
  final bool? decision;
  final bool onSchedule;
  OfficialChange? get adjustment =>
      decision == true && onSchedule && match.state == Relevance.related
      ? info.change
      : null;
}

Map<String, PersonalNotice> matchNotices(
  Map<String, Map<String, dynamic>> raw,
  Map<String, NoticeChoice> choices,
  StudentProfile? student,
  String account,
  StudentNumbers numbers,
  Set<String> courses, {
  Set<String> examSources=const {},
}) {
  final matcher = AudienceMatcher(student, account, numbers: numbers);
  final schedule = courses.map(normalizeAudience).toSet();
  final results = <String, PersonalNotice>{};
  for (final entry in raw.entries) {
    final info = NoticeInfo.fromJson(entry.value);
    final decision = choices[entry.key];
    final result = info.category==NoticeCategory.exam && examSources.contains(entry.key)
      ? const AudienceMatch(Relevance.related,['官方附件有本人已匹配的考试 ✓'])
      :matcher.match(info.target, exclusions: info.exclusions);
    final member =
        info.change != null &&
        schedule.contains(normalizeAudience(info.change!.course));
    results[entry.key] = PersonalNotice(
      info,
      decision?.apply(info.version, result) ?? result,
      decision?.version == info.version ? decision?.include : null,
      member,
    );
  }
  return results;
}

final _audienceLabel = RegExp(
  r'(?:面向对象|考试对象|参加对象|适用对象|报名对象|考试年级|选课对象|参赛对象|通知对象|活动对象|资助对象(?:及条件)?|申报对象|申请对象|参加人员|面向人群)[:：]?',
);
final _datePattern = RegExp(
  r'(?<!\d)(?:(20\d{2})[年./-])?(\d{1,2})[月./-](\d{1,2})(?:日|号)?(?!\d)',
);
final _timePattern = RegExp(r'(?<!\d)(\d{1,2})[:：](\d{2})(?!\d)');
final _round = RegExp(r'第[一二三四五六七八九十0-9]+(?:轮|批次?|阶段)');
final _departmentAction = RegExp(
  r'(?:请|由)?各(?:院系|系|学院|单位|部门)|院系(?:报|汇总|推荐)|教学单位|教学秘书|辅导员.*汇总|报送.*(?:处|部|学院)',
);
final _personalAction = RegExp(
  r'学生本人|请同学|个人申请|本人|学生(?:应|于|在|需)|报名|选课|补选|退选|申请人',
);
final _actionDate = RegExp(
  r'截止|截至|报名|申请|选课|补选|退选|报送|提交|活动时间|讲座时间|比赛时间|时间[:：]|开放时间|第.+轮|上报|前交|前将|前完成|前向',
);
final _deadline = RegExp(r'截止|截至|之前|前(?:报|提交|完成|上|交|将|向|发送|汇总|递交|$|，|。)');

NoticeWindow? _window(String text, DateTime? published) {
  final s = text.replaceAll(RegExp(r'\s+'), '').replaceAll('：', ':');
  if (!_actionDate.hasMatch(s)) return null;
  final dates = _datePattern.allMatches(s).toList();
  if (dates.isEmpty || dates.length > 2) return null;
  final times = _timePattern.allMatches(s).toList();
  DateTime? day(RegExpMatch m) {
    int? year = int.tryParse(m[1] ?? '');
    final month = int.parse(m[2]!);
    if (year == null &&
        published != null &&
        (published.month - month).abs() <= 5) {
      year = published.year;
    }
    if (year == null) return null;
    return checkedDate(year, month, int.parse(m[3]!));
  }

  DateTime? moment(DateTime? date, RegExpMatch? time) {
    if (date == null || time == null) return date;
    var h = int.parse(time[1]!);
    final min = int.parse(time[2]!);
    if (h > 23 || min > 59) return null;
    final label = s.substring(0, time.start);
    final f = RegExp('上午|下午|晚上').allMatches(label).lastOrNull;
    if (f != null && f[0] != '上午' && h > 0 && h < 12) h += 12;
    return date.add(Duration(hours: h, minutes: min));
  }

  final role = _departmentAction.hasMatch(s)
      ? WindowRole.department
      : _personalAction.hasMatch(s)
      ? WindowRole.personal
      : RegExp('活动时间|讲座时间|比赛时间').hasMatch(s)
      ? WindowRole.activity
      : WindowRole.unknown;
  final a = day(dates.first), b = day(dates.last);
  final onlyEnd =
      dates.length == 1 && times.length <= 1 && _deadline.hasMatch(s);
  final first = times.firstOrNull, last = times.lastOrNull;
  final beginTime =
      !onlyEnd &&
      first != null &&
      (dates.length == 1 || first.start < dates.last.start);
  final endTime =
      last != null &&
      (onlyEnd ||
          times.length == 2 ||
          dates.length == 2 && last.start > dates.last.start);
  final start = onlyEnd ? null : moment(a, beginTime ? first : null);
  final end = onlyEnd || dates.length == 2 || times.length == 2
      ? moment(b, endTime ? last : null)
      : null;
  final ambiguous =
      times.length > 2 ||
      (end != null && start != null && !start.isBefore(end));
  return NoticeWindow(
    role: role,
    round: _round.firstMatch(s)?[0] ?? '',
    text: StudentNumbers.display(text),
    start: ambiguous ? null : start,
    end: ambiguous ? null : end,
    startHasTime: !ambiguous && beginTime,
    endHasTime: !ambiguous && endTime,
  );
}

OfficialChange? _change(String text, SchoolTerm? term) {
  final course = RegExp(r'(?:课程名称|调课课程|课程)[:：]《?([^，,；;。\n》]{1,50})')
      .firstMatch(text)?[1];
  final time = RegExp(r'(?:调整后时间|新上课时间|调至|调整为|调课时间)[:：]?([^，,；;。\n]+)')
      .firstMatch(text)?[1];
  final room = RegExp(r'(?:新教室|调整后地点|调课地点|调整后教室|新上课地点)[:：]([^，,；;。\n]+)')
      .firstMatch(text)?[1];
  if (course == null ||
      time == null ||
      room == null ||
      RegExp('暂定|待定|另行通知|取消调课|拟调整').hasMatch(text)) {
    return null;
  }
  final day = examDate(time, term);
  final hours = const ExamSessions({}).resolve(time);
  if (day == null || hours == null) return null;
  return OfficialChange(
    course,
    day.add(Duration(minutes: hours.start)),
    day.add(Duration(minutes: hours.end)),
    room,
  );
}

NoticeInfo inspectNotice(
  NoticeItem item,
  NoticeBody body,
  StudentNumbers numbers,
  DateTime checked, {
  String? version,
}) {
  final lines = body.paragraphs
      .map((line) => line.replaceAll(RegExp(r'\s+'), ''))
      .where((line) => line.isNotEmpty)
      .toList();
  final targets = <String>[], exclusions = <String>[];
  final windows = <NoticeWindow>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final label = _audienceLabel.firstMatch(line);
    if (label != null && label.start < 16) {
      var target = line.substring(label.end);
      if (target.isEmpty && i + 1 < lines.length) {
        target = lines[i + 1].replaceFirst(RegExp(r'^[（(]?[一二1][)）.、]'), '');
      }
      target = target
          .replaceAll('福建师范大学协和学院', '')
          .replaceFirst(RegExp(r'^我[院校]'), '');
      target = target.split(RegExp('[。；;]')).first;
      target = target.split(RegExp('[，,](?=(?:体育)?保健班)')).first;
      if (target.isNotEmpty && target.length < 3000) {
        targets.add(numbers.protect(target));
      }
    }
    if (RegExp('保健班.{0,16}(?:不必|不需|无需|不)参加').hasMatch(line)) {
      exclusions.add('体育保健班');
    }
    for (final m in RegExp(
      r'[（(]([^()（）]{2,30}?)(?:学生)?(?:不参加|无需参加|不必参加)(?:选课|活动|报名)?[)）]',
    ).allMatches(line)) {
      exclusions.add(numbers.protect(m[1]!));
    }
    for (final part in line.split(RegExp('[；;。]'))) {
      if (part.length > 1000) continue;
      final window = _window(part, item.date);
      if (window != null) windows.add(window);
    }
  }
  if (targets.isEmpty) {
    final titleTarget = RegExp('全体在校生|全校师生|全院学生|全体学生').firstMatch(item.title);
    if (titleTarget != null) targets.add(titleTarget[0]!);
  }
  final category = categoryOf(item.title);
  final term = SchoolTerm.fromTitle(item.title);
  final safeBody = NoticeBody(
    paragraphs: body.paragraphs.map(StudentNumbers.display).toList(),
    images: body.images,
    attachments: body.attachments.map(
      (k, v) => MapEntry(StudentNumbers.display(k), v),
    ),
    links: body.links.map((k, v) => MapEntry(StudentNumbers.display(k), v)),
  );
  return NoticeInfo(
    item: item,
    version:
        version ??
        campusDigest([item.title, lines, body.attachments, body.images]),
    category: category,
    target: targets.toSet().join(';'),
    exclusions: exclusions.toSet().join(','),
    semester: term?.key ?? '',
    windows: windows.take(16).toList(),
    body: safeBody,
    checked: checked,
    change: category == NoticeCategory.change
        ? _change(safeBody.paragraphs.join('\n').replaceAll(' ', ''), term)
        : null,
  );
}
