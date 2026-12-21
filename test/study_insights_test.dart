import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/schedule/study_insights.dart';
import 'package:newclass/core/schedule/zhengfang_records.dart';

void main() {
  group('parseExamDateTime', () {
    test('老正方常见格式', () {
      expect(
        parseExamDateTime('2027年1月10日(09:00-11:00)'),
        DateTime(2027, 1, 10, 9),
      );
      expect(parseExamDateTime('2027-01-10 09:00'), DateTime(2027, 1, 10, 9));
      expect(parseExamDateTime('2027/1/10 9:00'), DateTime(2027, 1, 10, 9));
      expect(parseExamDateTime('2027.1.10'), DateTime(2027, 1, 10));
      expect(
        parseExamDateTime('2027年01月10日（周日）14:30-16:30'),
        DateTime(2027, 1, 10, 14, 30),
      );
      expect(parseExamDateTime('２０２７年１月１０日 ０９：００'), DateTime(2027, 1, 10, 9));
    });

    test('解析不了或日期非法返回 null', () {
      expect(parseExamDateTime(''), isNull);
      expect(parseExamDateTime('第18周周三'), isNull);
      expect(parseExamDateTime('1月10日 09:00'), isNull);
      expect(parseExamDateTime('2027年2月30日'), isNull);
      expect(parseExamDateTime('2027年13月1日'), isNull);
    });

    test('时间非法时只保留日期', () {
      expect(parseExamDateTime('2027年1月10日 25:99'), DateTime(2027, 1, 10));
    });
  });

  group('examCountdownLabel / sortExams', () {
    final now = DateTime(2027, 1, 8, 20);

    test('倒计时文案按自然日', () {
      expect(examCountdownLabel(DateTime(2027, 1, 8, 9), now), '今天');
      expect(examCountdownLabel(DateTime(2027, 1, 9), now), '明天');
      expect(examCountdownLabel(DateTime(2027, 1, 13), now), '还有 5 天');
      expect(examCountdownLabel(DateTime(2027, 1, 7), now), '已结束');
      expect(examCountdownLabel(null, now), isNull);
    });

    test('未结束升序置顶、解析不了居中、已结束降序在后', () {
      const exams = [
        ExamRecord(courseName: '已结束早', time: '2027年1月5日 09:00'),
        ExamRecord(courseName: '远', time: '2027年1月15日 09:00'),
        ExamRecord(courseName: '待定', time: '另行通知'),
        ExamRecord(courseName: '近', time: '2027年1月10日 09:00'),
        ExamRecord(courseName: '已结束晚', time: '2027年1月7日 09:00'),
      ];
      final sorted = sortExams(exams, now);
      expect(sorted.map((e) => e.courseName), ['近', '远', '待定', '已结束晚', '已结束早']);
      expect(nearestExamIndex(sorted, now), 0);
      expect(
        nearestExamIndex(const [
          ExamRecord(courseName: 'x', time: '2027年1月1日'),
        ], now),
        -1,
      );
    });
  });

  group('summarizeGrades', () {
    test('学分加权平均分/绩点/已修学分（不及格不计学分）', () {
      final summaries = summarizeGrades(const [
        GradeRecord(
          courseName: '高等数学',
          year: '2026-2027',
          term: '1',
          credit: '4.0',
          score: '88',
          gradePoint: '3.7',
        ),
        GradeRecord(
          courseName: '大学英语',
          year: '2026-2027',
          term: '1',
          credit: '2.0',
          score: '76',
          gradePoint: '2.7',
        ),
        GradeRecord(
          courseName: '体育',
          year: '2026-2027',
          term: '1',
          credit: '1.0',
          score: '55',
          gradePoint: '0',
        ),
      ]);
      expect(summaries, hasLength(1));
      final summary = summaries.single;
      expect(summary.label, '2026-2027 第1学期');
      expect(summary.averageWeighted, isTrue);
      expect(summary.averageScore, closeTo((88 * 4 + 76 * 2 + 55) / 7, 1e-9));
      expect(summary.gpaWeighted, isTrue);
      expect(summary.gpa, closeTo((3.7 * 4 + 2.7 * 2) / 7, 1e-9));
      expect(summary.earnedCredits, 6.0);
      expect(summary.scoredCount, 3);
    });

    test('等级成绩计学分但不进平均分；无学分时退化为简单平均', () {
      final summary = summarizeGrades(const [
        GradeRecord(courseName: '形势与政策', credit: '1', score: '合格'),
        GradeRecord(courseName: '军事理论', credit: '1', score: '不合格'),
        GradeRecord(courseName: '选修', score: '90'),
        GradeRecord(courseName: '选修二', score: '80'),
      ]).single;
      expect(summary.label, '成绩汇总');
      expect(summary.averageScore, 85);
      expect(summary.averageWeighted, isFalse);
      expect(summary.earnedCredits, 1.0);
      expect(summary.gpa, isNull);
    });

    test('多学期分组最新在前；全不可解析不产生汇总', () {
      final summaries = summarizeGrades(const [
        GradeRecord(courseName: 'a', year: '2025-2026', term: '2', score: '70'),
        GradeRecord(courseName: 'b', year: '2026-2027', term: '1', score: '90'),
        GradeRecord(courseName: 'c', score: '缺考'),
      ]);
      expect(summaries.map((s) => s.label), [
        '2026-2027 第1学期',
        '2025-2026 第2学期',
      ]);
      expect(
        summarizeGrades(const [GradeRecord(courseName: 'c', score: '缺考')]),
        isEmpty,
      );
    });
  });

  group('syncStatusLabel', () {
    final now = DateTime(2026, 12, 21, 12);

    test('今天/昨天/跨年与久未同步', () {
      expect(
        syncStatusLabel(DateTime(2026, 12, 21, 9, 5), now),
        '上次同步 今天 09:05 · 离线可查看已同步课表',
      );
      expect(
        syncStatusLabel(DateTime(2026, 12, 20, 21, 30), now),
        '上次同步 昨天 21:30 · 离线可查看已同步课表',
      );
      expect(
        syncStatusLabel(DateTime(2026, 12, 1, 8), now),
        '上次同步 12月1日 08:00 · 已 20 天未同步，连校园网可更新',
      );
      expect(
        syncStatusLabel(DateTime(2025, 12, 21, 8), DateTime(2026, 1, 5, 12)),
        contains('2025年12月21日'),
      );
    });

    test('从未同步（epoch 0）返回 null', () {
      expect(
        syncStatusLabel(DateTime.fromMillisecondsSinceEpoch(0), now),
        isNull,
      );
    });
  });
}
