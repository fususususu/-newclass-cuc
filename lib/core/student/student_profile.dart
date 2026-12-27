import 'dart:convert';

enum Training {
  regular('普通本科'),
  transfer('专升本');

  const Training(this.label);
  final String label;
}

/// 按招生网 https://cuc.fjnu.edu.cn/zs/133/list.htm 的 2023–2026 年
/// 普通本科及专升本计划维护。国际项目与管理系、经法系同名专业分开。
abstract final class Admissions {
  static const firstYear = 2023;
  static const lastYear = 2026;
  static const departments = <String, List<String>>{
    '文化产业系': ['学前教育', '汉语言文学', '广告学', '音乐表演', '动画', '环境设计', '产品设计', '休闲体育'],
    '经济与法学系': ['金融学', '投资学', '法学', '金融工程'],
    '管理学系': ['工商管理', '市场营销', '财务管理', '人力资源管理', '物业管理', '物流管理'],
    '国际商学系': ['国际经济与贸易', '国际商务', '电子商务', '会展经济与管理'],
    '外语系': ['英语', '日语', '商务英语'],
    '国际教育学院': ['金融学（实验班）', '财务管理（实验班）', '金融学（国际项目）', '财务管理（国际项目）'],
    '信息技术系': [
      '电子信息工程',
      '通信工程',
      '计算机科学与技术',
      '网络工程',
      '物联网工程',
      '数字媒体技术',
      '智能科学与技术',
      '数据科学',
    ],
  };

  static const _transfer = {
    '广告学',
    '英语',
    '动画',
    '电子信息工程',
    '数字媒体技术',
    '工商管理',
    '人力资源管理',
    '财务管理',
    '国际商务',
    '金融工程',
  };

  static List<String> majors(int year, Training type, String department) {
    if (year < firstYear || year > lastYear) return const [];
    return (departments[department] ?? const <String>[])
        .where((major) {
          if (type == Training.transfer) {
            return _transfer.contains(major) ||
                (year >= 2024 &&
                    const {'法学', '学前教育', '计算机科学与技术'}.contains(major)) ||
                (year == 2026 ? major == '物流管理' : major == '市场营销');
          }
          if (major == '会展经济与管理') return year <= 2024;
          if (major == '数据科学' || major.endsWith('（国际项目）')) return year >= 2026;
          if (major.endsWith('（实验班）')) return year < 2026;
          return true;
        })
        .toList(growable: false);
  }

  static Iterable<String> faculties(int year, Training type) =>
      departments.keys.where((d) => majors(year, type, d).isNotEmpty);

  // 只收录考试总表明示过的班号作为快捷选项，不根据名额或号段推断。
  static List<int> classes(int year, Training type, String major) =>
      knownClasses['$year/${type.name}/$major'] ?? const [];

  static const knownClasses = <String, List<int>>{
    '2023/regular/商务英语': [2, 3],
    '2023/regular/国际商务': [1, 2],
    '2023/regular/国际经济与贸易': [1, 2],
    '2023/regular/工商管理': [1],
    '2023/regular/电子商务': [1, 2],
    '2023/regular/财务管理': [1, 2],
    '2024/regular/商务英语': [1, 2],
    '2024/regular/国际商务': [1, 2],
    '2024/regular/国际经济与贸易': [1, 2],
    '2024/regular/工商管理': [1],
    '2024/regular/投资学': [1, 2],
    '2024/regular/数字媒体技术': [1, 2],
    '2024/regular/日语': [1, 2],
    '2024/regular/汉语言文学': [1, 2],
    '2024/regular/电子信息工程': [1, 2],
    '2024/regular/电子商务': [1, 2],
    '2024/regular/网络工程': [1, 2],
    '2024/regular/英语': [1, 2, 3, 4],
    '2024/regular/计算机科学与技术': [1, 2],
    '2024/regular/财务管理': [1, 2],
    '2025/regular/商务英语': [1, 2],
    '2025/regular/国际经济与贸易': [1, 2],
    '2025/regular/学前教育': [1],
    '2025/regular/数字媒体技术': [1, 2],
    '2025/regular/日语': [1, 2],
    '2025/regular/智能科学与技术': [1, 2],
    '2025/regular/物联网工程': [1, 2],
    '2025/regular/电子信息工程': [1, 2],
    '2025/regular/网络工程': [1, 2],
    '2025/regular/英语': [1, 2, 3, 4, 5],
    '2025/regular/计算机科学与技术': [1, 2],
    '2025/regular/财务管理': [1, 2],
    '2025/regular/通信工程': [1, 2],
    '2025/transfer/英语': [1, 2, 3],
    '2025/transfer/计算机科学与技术': [1, 2],
    '2026/regular/产品设计': [1],
    '2026/regular/人力资源管理': [1],
    '2026/regular/动画': [1],
    '2026/regular/商务英语': [1, 2],
    '2026/regular/国际商务': [1],
    '2026/regular/国际经济与贸易': [1, 2],
    '2026/regular/学前教育': [1],
    '2026/regular/市场营销': [1],
    '2026/regular/广告学': [1],
    '2026/regular/投资学': [1],
    '2026/regular/数字媒体技术': [1, 2],
    '2026/regular/日语': [1, 2],
    '2026/regular/智能科学与技术': [1, 2],
    '2026/regular/汉语言文学': [1],
    '2026/regular/法学': [1],
    '2026/regular/物业管理': [1],
    '2026/regular/物联网工程': [1, 2],
    '2026/regular/电子信息工程': [1, 2],
    '2026/regular/网络工程': [1, 2],
    '2026/regular/英语': [1, 2, 3, 4, 5],
    '2026/regular/计算机科学与技术': [1, 2],
    '2026/regular/通信工程': [1, 2],
    '2026/regular/金融学': [1, 2],
    '2026/regular/金融工程': [1],
    '2026/regular/音乐表演': [1],
    '2026/transfer/学前教育': [1],
    '2026/transfer/广告学': [1],
    '2026/transfer/数字媒体技术': [1, 2],
    '2026/transfer/电子信息工程': [1, 2],
    '2026/transfer/英语': [1, 2, 3],
    '2026/transfer/计算机科学与技术': [1, 2],
  };
}

/// 账号在凭据库中保存。画像持久层不复制账号、密码、学号或学号尾号。
class StudentProfile {
  const StudentProfile({
    required this.year,
    required this.training,
    required this.department,
    required this.major,
    this.classNo,
    this.sportsHealth,
    this.enrolled = true,
  });

  final int year;
  final Training training;
  final String department;
  final String major;
  final int? classNo;
  final bool? sportsHealth;
  final bool enrolled;

  String get summary =>
      '$year级 · ${training.label} · $major${classNo == null ? '' : '$classNo班'}';

  Map<String, dynamic> toJson() => {
    'year': year,
    'training': training.name,
    'department': department,
    'major': major,
    'class': classNo,
    'sports': sportsHealth,
    'enrolled': enrolled,
  };

  static StudentProfile? decode(String? raw) {
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final profile = StudentProfile(
        year: j['year'] as int,
        training: Training.values.byName(j['training'] as String),
        department: j['department'] as String,
        major: j['major'] as String,
        classNo: j['class'] as int?,
        sportsHealth: j['sports'] as bool?,
        enrolled: j['enrolled'] as bool? ?? true,
      );
      if (profile.year < 2000 ||
          profile.year > 2100 ||
          profile.major.trim().isEmpty ||
          profile.department.trim().isEmpty ||
          profile.classNo != null &&
              (profile.classNo! < 1 || profile.classNo! > 99)) {
        return null;
      }
      return profile;
    } catch (_) {
      return null;
    }
  }

  static String? serial(String account) {
    final value = account.trim();
    return RegExp(r'^\d{3,}$').hasMatch(value)
        ? value.substring(value.length - 3)
        : null;
  }
}
