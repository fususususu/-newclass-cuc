import 'zhengfang_records.dart';

/// 考试倒计时 / 成绩统计 / 同步状态文案的纯逻辑。
///
/// 数据全部来自教务页面解析结果；解析不了的字段一律不参与计算，
/// 绝不猜测或补造数值。

/// 鲁棒解析老正方考试时间字符串，如：
/// `2027年1月10日(09:00-11:00)`、`2027-01-10 09:00`、`2027/1/10 9:00`。
/// 无完整年月日或日期非法时返回 null（UI 不显示倒计时）。
DateTime? parseExamDateTime(String raw) {
  final text = _normalize(raw);
  final match = RegExp(
    r'(\d{4})\s*[年\-/.]\s*(\d{1,2})\s*[月\-/.]\s*(\d{1,2})\s*日?',
  ).firstMatch(text);
  if (match == null) return null;
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  if (month < 1 || month > 12 || day < 1 || day > 31) return null;
  final date = DateTime(year, month, day);
  // DateTime 会把 2月30日 之类溢出到下月，须回查。
  if (date.year != year || date.month != month || date.day != day) {
    return null;
  }
  final time = RegExp(r'(\d{1,2}):(\d{2})')
      .firstMatch(text.substring(match.end));
  if (time != null) {
    final hour = int.parse(time.group(1)!);
    final minute = int.parse(time.group(2)!);
    if (hour <= 23 && minute <= 59) {
      return DateTime(year, month, day, hour, minute);
    }
  }
  return date;
}

String _normalize(String raw) {
  final buffer = StringBuffer();
  for (final rune in raw.runes) {
    // 全角数字/冒号/点转半角，其余原样保留。
    if (rune >= 0xFF10 && rune <= 0xFF19) {
      buffer.writeCharCode(rune - 0xFF10 + 0x30);
    } else if (rune == 0xFF1A) {
      buffer.write(':');
    } else if (rune == 0xFF0E) {
      buffer.write('.');
    } else {
      buffer.writeCharCode(rune);
    }
  }
  return buffer.toString();
}

/// 以自然日计的考试倒计时文案；[exam] 为 null 时返回 null。
String? examCountdownLabel(DateTime? exam, DateTime now) {
  if (exam == null) return null;
  final days = DateTime.utc(
    exam.year,
    exam.month,
    exam.day,
  ).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
  return switch (days) {
    < 0 => '已结束',
    0 => '今天',
    1 => '明天',
    _ => '还有 $days 天',
  };
}

/// 考试排序：未结束的按时间升序在前（最近一场置顶），
/// 时间解析不了的保持原序居中，已结束的按时间降序在后。
List<ExamRecord> sortExams(List<ExamRecord> exams, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final decorated = [
    for (var i = 0; i < exams.length; i++)
      (index: i, exam: exams[i], at: parseExamDateTime(exams[i].time)),
  ];
  int rank(DateTime? at) {
    if (at == null) return 1;
    return DateTime(at.year, at.month, at.day).isBefore(today) ? 2 : 0;
  }

  decorated.sort((a, b) {
    final byRank = rank(a.at).compareTo(rank(b.at));
    if (byRank != 0) return byRank;
    if (a.at != null && b.at != null) {
      final byTime = rank(a.at) == 2
          ? b.at!.compareTo(a.at!)
          : a.at!.compareTo(b.at!);
      if (byTime != 0) return byTime;
    }
    return a.index.compareTo(b.index);
  });
  return [for (final item in decorated) item.exam];
}

/// 已排序列表中最近一场未结束考试的下标；没有则为 -1。
int nearestExamIndex(List<ExamRecord> sorted, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  for (var i = 0; i < sorted.length; i++) {
    final at = parseExamDateTime(sorted[i].time);
    if (at != null && !DateTime(at.year, at.month, at.day).isBefore(today)) {
      return i;
    }
  }
  return -1;
}

/// 一个学期的成绩汇总。数值字段为 null 表示无可解析数据，不展示。
class GradeSummary {
  const GradeSummary({
    required this.label,
    required this.averageScore,
    required this.averageWeighted,
    required this.gpa,
    required this.gpaWeighted,
    required this.earnedCredits,
    required this.scoredCount,
  });

  /// 如 `2026-2027 第1学期`；学年学期缺失时为 `成绩汇总`。
  final String label;

  /// 百分制成绩平均分（有学分时为学分加权）。
  final double? averageScore;
  final bool averageWeighted;

  /// 绩点平均（有学分时为学分加权）。
  final double? gpa;
  final bool gpaWeighted;

  /// 已修学分：及格（百分制 ≥60 或等级成绩通过）课程的学分之和。
  final double? earnedCredits;

  /// 参与平均分计算的百分制成绩门数。
  final int scoredCount;

  bool get hasData =>
      averageScore != null || gpa != null || earnedCredits != null;
}

double? _number(String raw, {required double min, required double max}) {
  final value = double.tryParse(raw.trim());
  if (value == null || !value.isFinite || value < min || value > max) {
    return null;
  }
  return value;
}

bool _passed(String score) {
  final text = score.trim();
  final numeric = _number(text, min: 0, max: 100);
  if (numeric != null) return numeric >= 60;
  if (text.contains('不') || text.contains('未')) return false;
  return const {
    '优秀',
    '良好',
    '中等',
    '及格',
    '合格',
    '通过',
    '优',
    '良',
    '中',
  }.contains(text);
}

/// 按学年+学期分组汇总，最新学期在前；无学年学期的归为一组排最后。
List<GradeSummary> summarizeGrades(List<GradeRecord> grades) {
  final groups = <(String, String), List<GradeRecord>>{};
  for (final grade in grades) {
    groups
        .putIfAbsent((grade.year.trim(), grade.term.trim()), () => [])
        .add(grade);
  }
  final keys = groups.keys.toList()
    ..sort((a, b) {
      if (a.$1.isEmpty != b.$1.isEmpty) return a.$1.isEmpty ? 1 : -1;
      final byYear = b.$1.compareTo(a.$1);
      if (byYear != 0) return byYear;
      final termA = int.tryParse(a.$2) ?? 0;
      final termB = int.tryParse(b.$2) ?? 0;
      return termB.compareTo(termA);
    });
  return [
    for (final key in keys)
      if (_summarize(key, groups[key]!) case final summary?
          when summary.hasData)
        summary,
  ];
}

GradeSummary? _summarize((String, String) key, List<GradeRecord> grades) {
  var scoreSum = 0.0, scoreWeight = 0.0, plainScoreSum = 0.0;
  var scored = 0, weightedScored = 0;
  var pointSum = 0.0, pointWeight = 0.0, plainPointSum = 0.0;
  var pointed = 0, weightedPointed = 0;
  var earned = 0.0;
  var hasCredit = false;
  for (final grade in grades) {
    final credit = _number(grade.credit, min: 0, max: 30);
    final usableCredit = credit != null && credit > 0 ? credit : null;
    if (usableCredit != null) {
      hasCredit = true;
      if (_passed(grade.score)) earned += usableCredit;
    }
    final score = _number(grade.score, min: 0, max: 100);
    if (score != null) {
      scored++;
      plainScoreSum += score;
      if (usableCredit != null) {
        weightedScored++;
        scoreSum += score * usableCredit;
        scoreWeight += usableCredit;
      }
    }
    final point = _number(grade.gradePoint, min: 0, max: 5);
    if (point != null) {
      pointed++;
      plainPointSum += point;
      if (usableCredit != null) {
        weightedPointed++;
        pointSum += point * usableCredit;
        pointWeight += usableCredit;
      }
    }
  }
  final (year, term) = key;
  final label = [
    if (year.isNotEmpty) year,
    if (term.isNotEmpty) '第$term学期',
  ].join(' ');
  return GradeSummary(
    label: label.isEmpty ? '成绩汇总' : label,
    // 仅当每门百分制成绩都有学分时才做加权，避免口径含混。
    averageScore: scored == 0
        ? null
        : weightedScored == scored
        ? scoreSum / scoreWeight
        : plainScoreSum / scored,
    averageWeighted: scored > 0 && weightedScored == scored,
    gpa: pointed == 0
        ? null
        : weightedPointed == pointed
        ? pointSum / pointWeight
        : plainPointSum / pointed,
    gpaWeighted: pointed > 0 && weightedPointed == pointed,
    earnedCredits: hasCredit ? earned : null,
    scoredCount: scored,
  );
}

/// 课表同步状态文案。fetchedAt 为 epoch 0（从未同步）时返回 null。
String? syncStatusLabel(DateTime fetchedAt, DateTime now) {
  if (fetchedAt.millisecondsSinceEpoch == 0) return null;
  final local = fetchedAt.toLocal();
  final days = DateTime.utc(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime.utc(local.year, local.month, local.day)).inDays;
  final clock =
      '${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}';
  final when = switch (days) {
    <= 0 => '今天 $clock',
    1 => '昨天 $clock',
    _ when local.year == now.year => '${local.month}月${local.day}日 $clock',
    _ => '${local.year}年${local.month}月${local.day}日 $clock',
  };
  if (days >= 14) {
    return '上次同步 $when · 已 $days 天未同步，连校园网可更新';
  }
  return '上次同步 $when · 离线可查看已同步课表';
}
