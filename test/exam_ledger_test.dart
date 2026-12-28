import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/exams/exam_ledger.dart';
import 'package:newclass/core/exams/exam_parser.dart';
import 'package:newclass/core/exams/exam_record.dart';
import 'package:newclass/core/exams/exam_time.dart';
import 'package:newclass/core/exams/workbook.dart';
import 'package:newclass/core/student/audience_matcher.dart';
import 'package:newclass/core/student/student_job.dart';
import 'package:newclass/core/student/student_numbers.dart';
import 'package:newclass/core/student/student_profile.dart';

const term = SchoolTerm(2026, 1);
const title = '2026-2027学年第一学期期末考试安排表';
const link = 'https://cuc.fjnu.edu.cn/jw/2026/1216/c777a46901/page.htm';
final key = List<int>.filled(32, 12);
final date = DateTime(2026, 12, 26);
final account = '105'.padLeft(12, '0');
final other = '005'.padLeft(12, '0');
final numbers = StudentNumbers(key);
const student = StudentProfile(
  year: 2026,
  training: Training.regular,
  department: '国际商学系',
  major: '国际经济与贸易',
  classNo: 2,
);
ExamRecord exam({
  String room = 'A2-102',
  String who = '26国贸93-140号',
  String note = '',
  DateTime? day,
  bool cancelled = false,
  String course = '应用写作',
  String source = link,
}) => ExamRecord(
  course: course,
  term: term.key,
  kind: ExamKind.normal,
  day: day ?? date,
  time: (start: 570, end: 690),
  room: room,
  audience: who,
  source: source,
  updated: date,
  notes: note,
  cancelled: cancelled,
);
List<PersonalExam> project(
  List<ExamRecord> records, {
  Map<String, ExamPreference> prefs = const {},
  String? owner,
}) => matchExams((
  records: records,
  manual: const [],
  preferences: prefs,
  profile: student,
  account: owner ?? account,
  localKey: key,
  courses: {'应用写作'},
));
int _slow(int n) {
  sleep(Duration(milliseconds: n));
  return n;
}

void main() {
  test('真实尾缀重修分组不泄漏到本级正常考试，跨班分室需核对', () {
    final rows = parseExamSheets(
      [
        (
          name: '考试总表',
          rows: [
            ['考试时间', '年级', '考试科目', '参加考试学生', '考试地点'],
            ['12月28日上午', '25级', '商务英语阅读C（iTEST）', '25商英2班，24商英重修2人', 'B3-401'],
            [
              '12月28日上午',
              '26级',
              '跨文化交际（iTEST）',
              '26英语（升本）2班，25英语（升本）重修1人,23英教重修1人',
              'B3-301',
            ],
            ['12月28日下午①', '26级', '合并教室', '26国贸', 'D5-501、502'],
            ['12月29日下午②', '25级', '年级标注冲突', '26国贸', 'B2-201'],
          ],
        ),
      ],
      title: title,
      source: link,
      checked: date,
      numbers: numbers,
    );
    expect(rows.first.audience, '25商英2班');
    expect(rows[1].kind, ExamKind.retake);
    expect(rows[1].audience, '24商英2人');
    expect(rows[2].audience, '26英语（升本）2班');
    expect(rows[3].audience, contains('25英语（升本）1人'));
    final candidates = project(rows);
    expect(
      candidates.singleWhere((e) => e.record.course == '合并教室').needsReview,
      isTrue,
    );
    expect(
      candidates.singleWhere((e) => e.record.course == '年级标注冲突').needsReview,
      isTrue,
    );
  });

  test('日期取考表标题和明确年份，不使用自然年', () {
    expect(SchoolTerm.fromTitle('2026—2027 学年第一学期')!.key, term.key);
    expect(SchoolTerm.fromTitle('2026-2028学年第一学期'), isNull);
    expect(examDate('12月26日', term), date);
    expect(examDate('1月6日上午', term), DateTime(2027, 1, 6));
    expect(examDate('2月24日', term), DateTime(2027, 2, 24));
    expect(examDate('2023-12-31 9:00-10:00', term), DateTime(2023, 12, 31));
    expect(examDate('6月24日', const SchoolTerm(2024, 2)), DateTime(2025, 6, 24));
    expect(examDate('2月30日', term), isNull);
    expect(examDate('1月6日、1月7日', term), isNull);
    expect(examDate('1月6日', null), isNull);
    expect(examDate('1月6日-8日', term), isNull);
  });
  test('本学期场次、非通用考试时间与下学期明示时间', () {
    final slots = ExamSessions.from(term, '');
    expect(slots.resolve('上午'), (start: 570, end: 690));
    expect(slots.resolve('下午①'), (start: 840, end: 960));
    expect(slots.resolve('下午②'), (start: 990, end: 1110));
    expect(slots.resolve('下午'), isNull);
    expect(slots.resolve('下午2:45－4:15'), (start: 885, end: 975));
    expect(slots.resolve('12月27日星期日上午8:30-10:00'), (start: 510, end: 600));
    expect(slots.resolve('1月6日晚上6:00-8:00'), (start: 1080, end: 1200));
    expect(slots.resolve('上午9:60-11:00'), isNull);
    expect(slots.resolve('上午10:00'), isNull);
    expect(
      ExamSessions.from(const SchoolTerm(2025, 1), '').resolve('上午'),
      isNull,
    );
    final next = ExamSessions.from(
      const SchoolTerm(2027, 1),
      '上午8：00-10：00，下午①1:00-3:00、②4:00-6:00',
    );
    expect(next.resolve('上午'), (start: 480, end: 600));
    expect(next.resolve('下午①'), (start: 780, end: 900));
    expect(next.resolve('下午②'), (start: 960, end: 1080));
  });
  for (final ext in ['xls', 'xlsx']) {
    test('脱敏总表 $ext · 多工作表、合并单元格及多层表头', () async {
      final bytes = File('test/fixtures/cuc_public_sample.$ext')
          .readAsBytesSync();
      final events = await studentJob(parseExamBook, (
        bytes: bytes,
        source: link,
        title: title,
        checked: date,
        localKey: key,
        sessions: null,
      ));
      expect(events.any((e) => e.sourceName.contains('卷安排')), isFalse);
      expect(
        events.where((e) => e.course == '应用写作' && e.kind == ExamKind.normal),
        hasLength(3),
      );
      expect(events.where((e) => e.kind == ExamKind.retake), hasLength(3));
      final exams = project(events);
      expect(exams.where((e) => e.active).map((e) => e.record.course), [
        '应用写作',
        '合并单元格验证',
        '市场营销学',
      ]);
      final entry = exams.singleWhere((e) => e.record.course == '合并单元格验证');
      expect(entry.record.start, DateTime(2027, 1, 6, 14));
      expect(entry.record.end, DateTime(2027, 1, 6, 16));
      expect(entry.record.room, 'A2-102');
      expect(entry.seat, isEmpty);
      expect(entry.record.notes, '免监考');
      expect(exams.first.match.reasons, contains('本人课表有同名课程 ✓'));
      expect(
        exams
            .where((e) => e.needsReview)
            .any((e) => e.record.kind == ExamKind.retake),
        isTrue,
      );
    });
  }
  test('独立重修、人数、完整学号归属和座位，普通缓存无原号', () {
    final events = parseExamSheets(
      [
        (
          name: '考表',
          rows: [
            ['考试时间', '考试对象', '课程名称', '考场', '座位号'],
            ['12月26日上午', '25计科1班，重修1人$account', '数学', 'B3-401', ''],
            ['1月4日上午', '26国贸2班', '物理', 'A2-101', '105'],
            ['1月5日上午', account, '公选', 'B3-202', '7'],
            ['1月6日晚上', other, '别人的考试', 'A1-301', '3'],
            ['1月7日下午', '26国贸2班', '英语', '具体见外语系安排表', ''],
            ['1月8日下午①', '26国贸2班', '课程缺考场', '', ''],
          ],
        ),
      ],
      title: title,
      source: link,
      checked: date,
      numbers: numbers,
    );
    expect(jsonEncode(events), isNot(contains(account)));
    expect(jsonEncode(events), isNot(contains(other)));
    final mine = project(events);
    expect(mine.first.record.kind, ExamKind.retake);
    expect(mine.first.active, isTrue);
    expect(mine.first.seat, isEmpty);
    expect(mine[1].seat, isEmpty);
    expect(mine[2].seat, '7');
    expect(mine.any((e) => e.record.course == '别人的考试'), isFalse);
    expect(mine.where((e) => e.needsReview), hasLength(2));
    expect(
      project(events, owner: other).any((e) => e.record.course == '公选'),
      isFalse,
    );
  });
  test('多个考场冲突不随机选，手动排除后重新计算', () {
    final a = exam(), b = exam(room: 'A1-402');
    final matched = project([a, b]);
    expect(
      matched.every(
        (e) => e.conflicts.length == 1 && e.needsReview && !e.active,
      ),
      isTrue,
    );
    final prefs = {b.id: ExamPreference(version: b.version, include: false)};
    expect(
      project([a, b], prefs: prefs).where((e) => e.active).single.record.room,
      a.room,
    );
  });
  test('重复记录与新旧多考场一对一，手动修改和确认在变更后保留待核对', () {
    final a = exam(), b = exam(room: 'A1-402');
    final local = a.revise({'manual': true, 'id': 'local'});
    final old = [a, b, local];
    final changed = exam(
      room: 'C1-201',
      day: date.add(const Duration(days: 1)),
      note: '闭卷',
    );
    final merged = mergeExams(
      old,
      [b, b, changed],
      complete: true,
      checked: date,
    );
    expect(merged, hasLength(3));
    expect(merged.singleWhere((e) => e.id == b.id).history, isEmpty);
    final fresh = merged.singleWhere((e) => e.id == a.id);
    expect(fresh.history.single, contains(a.room));
    expect(fresh.history.single, contains(changed.room));
    final pref = ExamPreference(
      version: a.version,
      include: false,
      edit: a.revise({'room': '个人修改'}),
    );
    final check = project([fresh], prefs: {a.id: pref}).single;
    expect(check.hidden, isFalse);
    expect(check.needsReview, isTrue);
    expect(check.preference.edit!.room, '个人修改');
    expect(check.record.room, changed.room);
    expect(ExamRecord.fromJson(fresh.toJson()).version, fresh.version);
  });
  test('确认纳入后移出待核对；缺失时间、合并考场仍不进入日程', () {
    final pending = exam().revise({'uncertainty': '补考、缓考合并'});
    final before = project([pending]).single;
    expect(before.needsReview, isTrue);
    final decided = ExamPreference(version: pending.version, include: true);
    final resolved = project([pending], prefs: {pending.id: decided}).single;
    expect(resolved.confirmed, isTrue);
    expect(resolved.needsReview, isFalse);
    expect(resolved.unresolved, isFalse);
    expect(resolved.active, isTrue);

    final stale = project(
      [pending],
      prefs: {pending.id: const ExamPreference(version: '旧版本', include: true)},
    ).single;
    expect(stale.needsReview, isTrue);

    for (final record in [
      exam().revise({'start': null, 'end': null}),
      exam(room: ''),
      exam(room: '具体见外语系安排表'),
      exam(room: 'D5-501、502'),
    ]) {
      expect(project([record]).single.needsReview, isTrue);
      final after = project(
        [record],
        prefs: {
          record.id: ExamPreference(version: record.version, include: true),
        },
      ).single;
      expect(after.confirmed, isTrue);
      expect(after.needsReview, isFalse);
      expect(after.unresolved, isTrue);
      expect(after.active, isFalse);
    }
  });
  test('空表、失败、分页缺失、完整新表漏列及明确取消', () {
    final old = [exam(), exam(course: '政治经济学', room: 'B1-101')];
    expect(mergeExams(old, [], complete: true, checked: date), same(old));
    expect(
      mergeExams(old, [old.first], complete: false, checked: date).last.missing,
      isFalse,
    );
    final missing = mergeExams(
      old,
      [old.first],
      complete: true,
      checked: date,
    ).last;
    expect(missing.missing, isTrue);
    expect(missing.cancelled, isFalse);
    expect(project([missing]).single.match.state, Relevance.review);
    final cancellation = mergeExams(
      old,
      [exam(cancelled: true)],
      complete: false,
      checked: date,
    );
    expect(
      cancellation.singleWhere((e) => e.id == old.first.id).cancelled,
      isTrue,
    );
    expect(project(cancellation).where((e) => e.active), hasLength(1));
  });
  test('处理超时终止任务，下一次可以正常运行', () async {
    await expectLater(
      studentJob(_slow, 2000, timeout: const Duration(milliseconds: 30)),
      throwsA(isA<TimeoutException>()),
    );
    expect(await studentJob(_slow, 1), 1);
    expect(() => readWorkbook(Uint8List(0)), throwsFormatException);
    expect(
      () => readWorkbook(Uint8List(maxExamFileBytes + 1)),
      throwsFormatException,
    );
  });
}
