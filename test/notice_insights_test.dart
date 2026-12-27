import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/exams/academic_data.dart';
import 'package:newclass/core/student/audience_matcher.dart';
import 'package:newclass/core/student/student_numbers.dart';
import 'package:newclass/core/student/student_profile.dart';
import 'package:newclass/features/notices/notice_insights.dart';
import 'package:newclass/features/notices/notices.dart';

void main() {
  final stamp = DateTime(2026, 12, 21);
  final ids = StudentNumbers(List.filled(32, 3));
  NoticeInfo info(String title, List<String> lines) => inspectNotice(
    NoticeItem(
      sourceId: 'jw',
      title: title,
      url: 'https://cuc.fjnu.edu.cn/jw/2026/1221/c777a47034/page.htm',
      date: stamp,
    ),
    NoticeBody(paragraphs: lines, images: const [], attachments: const {}),
    ids,
    stamp,
  );
  PersonalNotice match(
    NoticeInfo data, {
    bool? sports = false,
    Training training = Training.regular,
    String major = '国际经济与贸易',
    String department = '国际商学系',
    int year = 2026,
    NoticeChoice? choice,
    Set<String> courses = const {},
  }) => matchNotices(
    {'1': jsonDecode(jsonEncode(data))},
    {'1': ?choice},
    StudentProfile(
      year: year,
      training: training,
      department: department,
      major: major,
      sportsHealth: sports,
    ),
    '105'.padLeft(12, '0'),
    ids,
    courses,
  )['1']!;
  test('体育选课真实口径，排除专升本、体育保健班和休闲体育', () {
    final data = info('2026-2027学年第二学期2026级大学体育网上选课通知', [
      '一、选课面向对象：福建师范大学协和学院2026级在校本科生(专升本和休闲体育专业除外)，保健班(调适体育）的学生不必参加选课。',
      '第一轮选课时间：2026-12-24（周四）13:00至23:00，本轮可退选；',
      '第二轮选课时间:2026-12-25（周五）13:00至23:00。',
    ]);
    expect(data.category, NoticeCategory.selection);
    expect(
      match(data).match.state,
      Relevance.related,
      reason: match(data).match.reasons.toString(),
    );
    expect(match(data, sports: null).match.state, Relevance.review);
    expect(match(data, sports: true).match.state, Relevance.unrelated);
    expect(
      match(data, training: Training.transfer).match.state,
      Relevance.unrelated,
    );
    expect(
      match(data, major: '休闲体育', department: '文化产业系').match.state,
      Relevance.unrelated,
    );
    expect(data.windows.map((w) => w.round), ['第一轮', '第二轮']);
    expect(data.windows.first.start, DateTime(2026, 12, 24, 13));
    expect(data.windows.last.personalDeadline, DateTime(2026, 12, 25, 23));
  });
  test('公选课对象的并集与全公告排除项，日期沿用发布年', () {
    final data = info('院公共选修课选课通知', [
      '一、面向对象：2024、2025级本科生、2026级专升本学生。（国际教育学院学生不参加选课）',
      '第一轮选课时间：12月16日周三中午13:00—23:00。',
    ]);
    expect(
      match(data, training: Training.transfer).match.state,
      Relevance.related,
    );
    expect(match(data).match.state, Relevance.unrelated);
    expect(match(data, year: 2025).match.state, Relevance.review);
    expect(
      match(data, year: 2025, department: '国际教育学院').match.state,
      Relevance.unrelated,
    );
    expect(data.windows.single.personalDeadline, DateTime(2026, 12, 16, 23));
  });
  test('明确区分院系报送，不将发布时间、系别关键词用作匹配证据', () {
    final data = info('关于征集创新大赛培育项目的通知', [
      '国际商学系协助举办。',
      '请各院系按照要求遴选推荐，并于2027年3月5日前报送汇总表至创新创业学院。',
    ]);
    expect(data.windows.single.role, WindowRole.department);
    expect(data.windows.single.end, DateTime(2027, 3, 5));
    expect(data.windows.single.personalDeadline, isNull);
    expect(match(data).match.state, Relevance.review);
    expect(
      match(data, choice: NoticeChoice(data.version, true)).match.state,
      Relevance.related,
    );
    expect(
      match(data, choice: const NoticeChoice('old', true)).match.state,
      Relevance.review,
    );
  });
  test('本人确认、与课表相符且新地点时间明确的调课才投影', () {
    final data = info('2026-2027学年第一学期调课通知', [
      '适用对象：26国贸',
      '课程名称：应用写作',
      '调整后时间：2027年1月6日14:00-16:00',
      '调整后地点：A2-101',
    ]);
    final choice = NoticeChoice(data.version, true);
    expect(match(data, choice: choice).adjustment, isNull);
    expect(match(data, courses: {'应用写作'}).adjustment, isNull);
    expect(
      match(data, courses: {'应用写作'}, choice: choice).adjustment!.start,
      DateTime(2027, 1, 6, 14),
    );
  });
  test('不同通知列表结构，旧通知仍过滤', () {
    for (final id in ['stu', 'cxcy', 'info', 'tsg']) {
      final src = NoticeSources.byId(id);
      final test =
          '<li><a href="/$id/2026/1202/c${src.columnId}a500/page.htm"><b>校内通知</b></a></li>'
          '<li><a href="/$id/2026/1129/c${src.columnId}a501/page.htm">历史通知</a><span>2026-11-29</span></li>';
      final notices = parseNoticeList(test, src);
      expect(notices.single.title, '校内通知');
      expect(notices.single.date, DateTime(2026, 12, 2));
    }
  });
}
