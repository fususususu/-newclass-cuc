import 'notices.dart';

/// 内置种子通知（2026-12-21 抓取官网各栏目 12 月通知快照）。
/// 手机网络抓官网慢/失败时先显示种子，更新成功后被真实数据覆盖，
/// 保证通知页永远有内容、不会一直加载空白。
final noticeSeed = <NoticeItem>[
  NoticeItem(sourceId: 'jw', title: '2026-2027学年第二学期2026级大学体育网上选课通知', url: 'https://cuc.fjnu.edu.cn/jw/2026/1221/c777a47034/page.htm', columnName: '教学公告', date: DateTime(2026, 12, 21)),
  NoticeItem(sourceId: 'jw', title: '2026-2027学年第一学期期末考试安排表', url: 'https://cuc.fjnu.edu.cn/jw/2026/1216/c777a46901/page.htm', columnName: '教学公告', date: DateTime(2026, 12, 16)),
  NoticeItem(sourceId: 'jw', title: '关于开展学院2025年“人工智能+”系列课程结项验收工作的通知', url: 'https://cuc.fjnu.edu.cn/jw/2026/1215/c777a46873/page.htm', columnName: '教学公告', date: DateTime(2026, 12, 15)),
  NoticeItem(sourceId: 'jw', title: '关于2026-2027学年第二学期院公共选修课选课的通知--24、25本科', url: 'https://cuc.fjnu.edu.cn/jw/2026/1211/c777a46796/page.htm', columnName: '教学公告', date: DateTime(2026, 12, 11)),
  NoticeItem(sourceId: 'jw', title: '关于做好2027届毕业生产业实践教学工作的通知', url: 'https://cuc.fjnu.edu.cn/jw/2026/1211/c777a46788/page.htm', columnName: '教学公告', date: DateTime(2026, 12, 11)),
  NoticeItem(sourceId: 'jw', title: '关于公布2026-2027学年学生申请转专业名单的通知', url: 'https://cuc.fjnu.edu.cn/jw/2026/1209/c777a46697/page.htm', columnName: '教学公告', date: DateTime(2026, 12, 9)),
  NoticeItem(sourceId: 'jw', title: '关于公布2026年度院级本科教育教学研究项目结题验收结果的通知', url: 'https://cuc.fjnu.edu.cn/jw/2026/1208/c777a46685/page.htm', columnName: '教学公告', date: DateTime(2026, 12, 8)),
  NoticeItem(sourceId: 'jfx', title: '经济与法学系关于公布2026-2027学年法学转专业考核结果的通知', url: 'https://cuc.fjnu.edu.cn/jfx/2026/1219/c415a46987/page.htm', columnName: '通知公告', date: DateTime(2026, 12, 19)),
  NoticeItem(sourceId: 'jfx', title: '经济与法学系关于2026-2027学年法学转专业面试名单的公示', url: 'https://cuc.fjnu.edu.cn/jfx/2026/1219/c415a46984/page.htm', columnName: '通知公告', date: DateTime(2026, 12, 19)),
  NoticeItem(sourceId: 'jfx', title: '经济与法学系关于公布2026-2027学年金融学转专业考核结果的通知', url: 'https://cuc.fjnu.edu.cn/jfx/2026/1216/c415a46915/page.htm', columnName: '通知公告', date: DateTime(2026, 12, 16)),
  NoticeItem(sourceId: 'jfx', title: '公示', url: 'https://cuc.fjnu.edu.cn/jfx/2026/1215/c415a46885/page.htm', columnName: '通知公告', date: DateTime(2026, 12, 14)),
  NoticeItem(sourceId: 'jfx', title: '关于2026年第三批团员发展对象名单公示', url: 'https://cuc.fjnu.edu.cn/jfx/2026/1214/c415a46837/page.htm', columnName: '通知公告', date: DateTime(2026, 12, 14)),
  NoticeItem(sourceId: 'jfx', title: '经济与法学系关于2026-2027学年学生转专业考核流程的通知', url: 'https://cuc.fjnu.edu.cn/jfx/2026/1211/c415a46812/page.htm', columnName: '通知公告', date: DateTime(2026, 12, 11)),
  NoticeItem(sourceId: 'wyx', title: '外语系关于公布2026-2027学年学生转专业考核结果的通知', url: 'https://cuc.fjnu.edu.cn/wyx/2026/1216/c851a46911/page.htm', columnName: '公开公示', date: DateTime(2026, 12, 16)),
  NoticeItem(sourceId: 'wyx', title: '外语系2025级学生党支部预备党员转正公示', url: 'https://cuc.fjnu.edu.cn/wyx/2026/1216/c851a46903/page.htm', columnName: '公开公示', date: DateTime(2026, 12, 16)),
  NoticeItem(sourceId: 'wyx', title: '外语系2024级学生党支部预备党员转正公示', url: 'https://cuc.fjnu.edu.cn/wyx/2026/1215/c851a46893/page.htm', columnName: '公开公示', date: DateTime(2026, 12, 16)),
  NoticeItem(sourceId: 'wyx', title: '外语系2026年度教职工考核公示', url: 'https://cuc.fjnu.edu.cn/wyx/2026/1216/c851a46902/page.htm', columnName: '公开公示', date: DateTime(2026, 12, 15)),
  NoticeItem(sourceId: 'glx', title: '管理学系关于公布2026-2027学年学生转专业考核结果的通知', url: 'https://cuc.fjnu.edu.cn/glx/2026/1216/c654a46921/page.htm', columnName: '通知公告', date: DateTime(2026, 12, 16)),
  NoticeItem(sourceId: 'glx', title: '管理学系关于2026-2027学年财务管理转专业面试名单的公示', url: 'https://cuc.fjnu.edu.cn/glx/2026/1216/c654a46906/page.htm', columnName: '通知公告', date: DateTime(2026, 12, 16)),
  NoticeItem(sourceId: 'glx', title: '管理学系关于2026第三批团员发展拟确定名单的公示', url: 'https://cuc.fjnu.edu.cn/glx/2026/1214/c654a46870/page.htm', columnName: '通知公告', date: DateTime(2026, 12, 14)),
  NoticeItem(sourceId: 'glx', title: '管理学系关于2026-2027学年学生转专业考核流程的通知', url: 'https://cuc.fjnu.edu.cn/glx/2026/1211/c654a46795/page.htm', columnName: '通知公告', date: DateTime(2026, 12, 11)),
];
