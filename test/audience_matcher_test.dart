import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/student/audience_matcher.dart';
import 'package:newclass/core/student/student_numbers.dart';
import 'package:newclass/core/student/student_profile.dart';

StudentProfile profile({
  int? cls = 2,
  String department = '国际商学系',
  String major = '国际经济与贸易',
  bool? sports,
  Training training = Training.regular,
}) => StudentProfile(
  year: 2026,
  training: training,
  department: department,
  major: major,
  classNo: cls,
  sportsHealth: sports,
);
void main() {
  const yes = Relevance.related,
      no = Relevance.unrelated,
      maybe = Relevance.review;
  final account = '105'.padLeft(12, '0');
  final other = '005'.padLeft(12, '0');
  final engine = AudienceMatcher(profile(), account);
  for (final entry in <String, Relevance>{
    '26国贸': yes,
    '26国贸1班1–48号': no,
    '26国贸2班93–140号': yes,
    '26国贸2班141–187号': no,
    '26电商53–105号': no,
    '26国贸（专升本）93–140号': no,
    '26国贸2班（105号除外）': no,
    '26国贸部分学生5人': maybe,
    '26国贸（不含105号）': no,
    '仅限26国贸2班': yes,
    '26国贸２班 ００１-０５０、５１—１００号、１０１～１０５号': yes,
    '26国贸1至20号、105号': yes,
    '26国贸96-104、106-120号': no,
    '26国贸1、5、7号': no,
    '26国贸105人': maybe,
    '26国贸2班95人': yes,
    '26级国贸2班（105号无需参加）': no,
    '26国贸2班（1号、5号、105号不参加）': no,
    '26国贸2班（5号除外）': yes,
    '26级管理学系、国际商学系（电子商务专业除外）': yes,
    '26国贸1、2班': yes,
    '26国贸2班、26电商（105号除外）': yes,
    '26国贸1班93-140号、26国贸2班141-187号': no,
    '26国贸体育保健班': maybe,
    '26国贸体育保健班除外': maybe,
    '26国贸（含专升本）': yes,
    '26国贸专本': no,
    '26国贸（升本）': no,
    '26级电商、国贸2班93-140号': yes,
    '25级电商、国贸2班93-140号': no,
    '25电商、24计科、国贸2班': maybe,
    '26级国贸、机电未知专业': yes,
    '26国贸1班，国贸2班': yes,
    '2026级国际经济与贸易专业': yes,
    '考试对象：26国贸': yes,
    '26国贸（考场105、座位号005）': yes,
    '77人': maybe,
    '重修7人': maybe,
    '座位号105': maybe,
    '第105考场': maybe,
    '09:30-11:30': maybe,
    '26级部分学生': maybe,
    '26级外语系': no,
    '国贸2班学号前44号': maybe,
  }.entries) {
    test('考表 · ${entry.key}', () {
      final hit = engine.match(entry.key, use: AudienceUse.exam);
      expect(hit.state, entry.value, reason: hit.reasons.join(','));
    });
  }
  test('跨百、前导零、缺班号不会猜，以及普本专本隔离', () {
    final m = AudienceMatcher(profile(cls: null), other);
    expect(m.match('26国贸1、5、7号', use: AudienceUse.exam).state, yes);
    expect(m.match('26国贸1班1-48号', use: AudienceUse.exam).state, maybe);
    expect(m.match('26国贸1-48号', use: AudienceUse.exam).state, yes);
    for (final n in [98, 99, 100, 101, 102]) {
      expect(
        AudienceMatcher(
          profile(),
          '$n'.padLeft(12, '0'),
        ).match('26国贸099-101号', use: AudienceUse.exam).state,
        n >= 99 && n <= 101 ? yes : no,
      );
    }
    final transfer = AudienceMatcher(
      profile(training: Training.transfer),
      account,
    );
    expect(transfer.match('26国贸', use: AudienceUse.exam).state, no);
    expect(transfer.match('26国贸（升本）', use: AudienceUse.exam).state, yes);
    expect(transfer.match('26国贸（含专升本）', use: AudienceUse.exam).state, yes);
    expect(transfer.match('普通本科及专升本学生').state, yes);
    expect(transfer.match('本科生').state, maybe);
    expect(transfer.match('全体在校生').state, yes);
    expect(transfer.match('26国贸').state, yes);
    expect(transfer.match('26国贸', use: AudienceUse.makeup).state, no);
  });
  test('排除仅限局部，别名完整词与特殊身份', () {
    final local = AudienceMatcher(
      profile(department: '管理学系', major: '工商管理', sports: true),
      account,
    );
    const groups = '26级管理学系、文化产业系（休闲体育专业除外）';
    expect(local.match(groups).state, yes);
    expect(local.match('26级管理系工商专业').state, yes);
    expect(local.match('2026级工管体育保健班').state, yes);
    expect(local.match('26工商（体育保健班除外）').state, no);
    final sports = AudienceMatcher(
      profile(department: '文化产业系', major: '休闲体育'),
      account,
    );
    expect(sports.match(groups).state, no);
    expect(local.match('26工商管理学').state, maybe);
    expect(local.match('25级管理系、文化产业系（休闲体育专业除外）').state, no);
  });
  test('完整学号、冲突与非本级重修，名单标记不可回显', () {
    final ids = StudentNumbers(List.filled(32, 13));
    final m = AudienceMatcher(profile(), account, numbers: ids);
    final raw = '26国贸2班（$other、$account）';
    final protected = ids.protect(raw);
    expect(protected, isNot(contains(other)));
    expect(StudentNumbers.display(protected), isNot(contains('【ID')));
    expect(m.match(protected, use: AudienceUse.exam).exactId, isTrue);
    expect(m.match(other, use: AudienceUse.exam).state, no);
    final conflict = m.match('25电商$account', use: AudienceUse.exam);
    expect(conflict.state, maybe);
    expect(conflict.conflict, isTrue);
    expect(m.match('重修1人$account', use: AudienceUse.retake).state, yes);
    expect(m.match('26国贸', use: AudienceUse.retake).state, maybe);
    expect(m.match('26国贸93-140号', use: AudienceUse.retake).state, yes);
    for (final use in [AudienceUse.makeup, AudienceUse.deferred]) {
      expect(m.match('26国贸93-140号', use: use).state, maybe);
      expect(m.match('26国贸2班', use: use, personalEvidence: true).state, yes);
      expect(m.match(protected, use: use).state, yes);
    }
  });
}
