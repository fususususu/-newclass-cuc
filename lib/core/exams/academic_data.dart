import '../student/audience_matcher.dart';
import 'exam_record.dart';

class AcademicCatalog {
  const AcademicCatalog({
    this.exams = const [],
    this.notices = const {},
    this.resources = const {},
    this.checked,
    this.examsChecked,
    this.generation = 0,
  });
  final List<ExamRecord> exams;
  // 公告和 HTTP 校验信息按文章号、附件地址复用，与当前登录账号无关。
  final Map<String, Map<String, dynamic>> notices;
  final Map<String, Map<String, dynamic>> resources;
  final DateTime? checked, examsChecked;
  final int generation;

  Map<String, dynamic> toJson() => {
    'schema': 1,
    'exams': exams.map((e) => e.toJson()).toList(),
    'notices': notices,
    'resources': resources,
    'checked': checked?.toIso8601String(),
    'examsChecked': examsChecked?.toIso8601String(),
    'generation': generation,
  };
  factory AcademicCatalog.fromJson(Map<String, dynamic> j) {
    if (j['schema'] != 1) throw const FormatException('本地考表版本不兼容');
    return AcademicCatalog(
      exams: (j['exams'] as List).map((e) => ExamRecord.fromJson(e)).toList(),
      notices: (j['notices'] as Map).cast<String, Map<String, dynamic>>(),
      resources: (j['resources'] as Map).cast<String, Map<String, dynamic>>(),
      checked: DateTime.tryParse(j['checked'] ?? ''),
      examsChecked: DateTime.tryParse(j['examsChecked'] ?? ''),
      generation: j['generation'] ?? 0,
    );
  }
}

class NoticeChoice {
  const NoticeChoice(this.version, this.include);
  final String version;
  final bool include;
  Map<String, dynamic> toJson() => {'version': version, 'include': include};
  factory NoticeChoice.fromJson(Map<String, dynamic> j) =>
      NoticeChoice(j['version'], j['include']);

  AudienceMatch apply(String current, AudienceMatch origin) {
    if (version != current) return origin.review('公告内容已变更，请重新核实');
    return AudienceMatch(include ? Relevance.related : Relevance.unrelated, [
      ...origin.reasons,
      include ? '本人已确认纳入' : '本人已排除',
    ]);
  }
}

class PersonalAgenda {
  const PersonalAgenda({
    this.manual = const [],
    this.preferences = const {},
    this.choices = const {},
  });
  final List<ExamRecord> manual;
  final Map<String, ExamPreference> preferences;
  final Map<String, NoticeChoice> choices;

  PersonalAgenda replace({
    List<ExamRecord>? manual,
    Map<String, ExamPreference>? preferences,
    Map<String, NoticeChoice>? choices,
  }) => PersonalAgenda(
    manual: manual ?? this.manual,
    preferences: preferences ?? this.preferences,
    choices: choices ?? this.choices,
  );
  Map<String, dynamic> toJson() => {
    'schema': 1,
    'manual': manual.map((e) => e.toJson()).toList(),
    'preferences': preferences.map((k, v) => MapEntry(k, v.toJson())),
    'choices': choices.map((k, v) => MapEntry(k, v.toJson())),
  };
  factory PersonalAgenda.fromJson(Map<String, dynamic> j) {
    if (j['schema'] != 1) throw const FormatException('个人安排版本不兼容');
    return PersonalAgenda(
      manual: (j['manual'] as List).map((e) => ExamRecord.fromJson(e)).toList(),
      preferences: (j['preferences'] as Map<String, dynamic>).map(
        (k, v) => MapEntry(k, ExamPreference.fromJson(v)),
      ),
      choices: (j['choices'] as Map<String, dynamic>).map(
        (k, v) => MapEntry(k, NoticeChoice.fromJson(v)),
      ),
    );
  }
}
