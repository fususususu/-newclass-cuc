import 'student_profile.dart';

/// 缩写取自教务部学生考试对象列与公共课考试年级列。先匹配最长的完整词。
const departmentAliases = <String, String>{
  '管理系': '管理学系',
  '经法系': '经济与法学系',
  '国商系': '国际商学系',
  '文产系': '文化产业系',
  '信技系': '信息技术系',
  '智能工程与先进技术学院': '信息技术系',
  '智能工程与先进技术学院(信息技术系)': '信息技术系',
  '马克思主义学院': '马克思主义学院',
};
const majorAliases = <String, String>{
  '工商': '工商管理',
  '工管': '工商管理',
  '国贸': '国际经济与贸易',
  '电商': '电子商务',
  '国商': '国际商务',
  '会展': '会展经济与管理',
  '商英': '商务英语',
  '人力': '人力资源管理',
  '市营': '市场营销',
  '财管': '财务管理',
  '物业': '物业管理',
  '物流': '物流管理',
  '金工': '金融工程',
  '金融': '金融学',
  '投资': '投资学',
  '计科': '计算机科学与技术',
  '网工': '网络工程',
  '网络': '网络工程',
  '电信': '电子信息工程',
  '数媒': '数字媒体技术',
  '通信': '通信工程',
  '智科': '智能科学与技术',
  '智能': '智能科学与技术',
  '物联': '物联网工程',
  '物联网': '物联网工程',
  '学前': '学前教育',
  '汉语言': '汉语言文学',
  '广告': '广告学',
  '休体': '休闲体育',
  '音表': '音乐表演',
  '产设': '产品设计',
  '环设': '环境设计',
};

String normalizeAudience(String text) => text
    .replaceAllMapped(
      RegExp(r'[！-～]'),
      (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0xfee0),
    )
    .replaceAll(RegExp(r'[\s\u200b\ufeff]'), '')
    .replaceAll(RegExp('[–—‐‑−﹣~～至到]'), '-')
    .replaceAll('、', ',')
    .replaceAll('；', ';');

final facultyTerms = <String, String>{
  for (final v in Admissions.departments.keys) v: v,
  ...departmentAliases,
};
final majorTerms = <String, String>{
  for (final v in Admissions.departments.values.expand((m) => m))
    normalizeAudience(v): v,
  ...majorAliases,
};
