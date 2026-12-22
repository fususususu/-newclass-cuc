import '../models/course.dart';

/// 调停补课标记分类：停课、调走（原时段）、调入/补课（新时段）。
/// 解析器把完整短标签写进 [Course.flag]，如「停·原周四第5-6节→补到周六第3-4节」
/// 「调·推迟至周五第7-8节」「补·原周四第5-6节补到周六第5-6节」；
/// 旧缓存只有「停课」「调·推迟至周五」等简标，这里同样识别。
enum ChangeMarkKind { cancelled, movedAway, movedIn, makeup }

class ChangeMark {
  const ChangeMark(this.kind, this.label);

  final ChangeMarkKind kind;

  /// 完整短标签（flag 原文，P 归一为「调课」）。
  final String label;

  /// 角标单字。
  String get badge => switch (kind) {
    ChangeMarkKind.cancelled => '停',
    ChangeMarkKind.movedAway || ChangeMarkKind.movedIn => '调',
    ChangeMarkKind.makeup => '补',
  };

  String get title => switch (kind) {
    ChangeMarkKind.cancelled => '停课',
    ChangeMarkKind.movedAway => '调课（原时段不上）',
    ChangeMarkKind.movedIn => '调课（调到此时段）',
    ChangeMarkKind.makeup => '补课',
  };
}

/// 课程的调停补课标记；无标记返回 null。
ChangeMark? changeMark(Course course) {
  final flag = course.flag.trim();
  if (flag.isEmpty) return null;
  if (flag == 'P') return const ChangeMark(ChangeMarkKind.movedIn, '调课');
  if (flag == '停课' || flag.startsWith('停·')) return ChangeMark(ChangeMarkKind.cancelled, flag);
  if (flag == '补课' || flag.startsWith('补·')) return ChangeMark(ChangeMarkKind.makeup, flag);
  if (flag == '调课' || flag.startsWith('调·')) {
    // 「调·原周四…」是调入的新时段；「调·推迟/提前至…」「调·改至…」是原时段。
    final kind = flag.contains('原周') || flag.contains('原第')
        ? ChangeMarkKind.movedIn
        : ChangeMarkKind.movedAway;
    return ChangeMark(kind, flag);
  }
  return null;
}

bool hasChangeMark(Course course) => changeMark(course) != null;

/// 某周全部调停补课变动，按星期、节次排序。标记课程的 weeks 已被解析器
/// 拆分到受影响周，weeks 为空（每周）的标记不计入，避免误报每一周。
List<Course> weekChangeCourses(Iterable<Course> courses, int week) {
  final result = [
    for (final course in courses)
      if (hasChangeMark(course) && course.weeks.contains(week)) course,
  ];
  result.sort((a, b) {
    final day = a.day.compareTo(b.day);
    return day != 0 ? day : a.startSection.compareTo(b.startSection);
  });
  return result;
}
