import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/exams/exam_record.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/student/audience_matcher.dart';
import 'package:newclass/features/exams/academic_store.dart';
import 'package:newclass/features/exams/exam_center.dart';
import 'package:newclass/features/exams/exam_detail.dart';
import 'package:newclass/features/notices/notices.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

final _now = DateTime(2026, 12, 28, 9);

PersonalExam _pending(String course, int start) => PersonalExam(
  original: ExamRecord(
    course: course,
    term: '2026-2027学年第一学期',
    kind: ExamKind.retake,
    day: DateUtils.dateOnly(_now).add(const Duration(days: 1)),
    time: (start: start, end: start + 120),
    room: 'B2-301',
    audience: '重修7人',
    source: 'https://cuc.fjnu.edu.cn/jw/2026/1216/c777a46901/page.htm',
    updated: _now,
  ),
  match: const AudienceMatch(Relevance.review, ['未列本人学号']),
  preference: const ExamPreference(),
);

class _ReviewStore extends AcademicStore {
  _ReviewStore(super.settings, List<PersonalExam> seed)
    : items = seed,
      super(clock: () => _now);

  final List<PersonalExam> items;

  @override
  bool get ready => true;

  @override
  List<PersonalExam> get exams => items;

  @override
  Future<void> refresh({bool manual = false, List<NoticeItem>? listed}) async {}

  @override
  Future<void> changeExam(
    AcademicSession owner,
    PersonalExam exam,
    Map<String, dynamic> fields,
  ) async {
    final index = items.indexWhere((e) => e.original.id == exam.original.id);
    if (index < 0) throw StateError('考试记录不存在');
    final current = items[index];
    final preference = current.preference.update({
      'version': current.original.version,
      ...fields,
    });
    final include = fields['include'];
    items[index] = PersonalExam(
      original: current.original,
      match: include == true
          ? AudienceMatch(Relevance.related, [
              ...current.match.reasons,
              '本人已确认纳入 ✓',
            ], exactId: current.match.exactId)
          : current.match,
      preference: preference,
      conflicts: current.conflicts,
      seat: current.seat,
    );
    notifyListeners();
  }
}

void main() {
  Future<_ReviewStore> render(
    WidgetTester tester,
    List<PersonalExam> items, {
    bool initialReview = true,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsStore(
      await SharedPreferences.getInstance(),
      FakeCredentialStore(),
    );
    addTearDown(settings.dispose);
    await settings.saveSetup(account: '000105', password: 'test');
    final store = _ReviewStore(settings, items);
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsStore>.value(value: settings),
          ChangeNotifierProvider<AcademicStore>.value(value: store),
        ],
        child: MaterialApp(home: ExamCenter(initialReview: initialReview)),
      ),
    );
    await tester.pumpAndSettle();
    return store;
  }

  testWidgets('待核对排除后自动进入下一条，全部决定后返回考试中心', (tester) async {
    final store = await render(tester, [
      _pending('英语（专项）', 840),
      _pending('高等数学Ⅱ(A)', 570),
    ]);
    final englishId = store.items[0].original.id;
    final mathId = store.items[1].original.id;

    await tester.ensureVisible(find.text('高等数学Ⅱ(A)'));
    await tester.tap(find.text('高等数学Ⅱ(A)'));
    await tester.pumpAndSettle();
    expect(find.byType(ExamDetailPage), findsOneWidget);
    await tester.tap(find.text('排除本条'));
    await tester.pumpAndSettle();
    expect(find.byType(ExamDetailPage), findsOneWidget);
    expect(
      tester.widget<ExamDetailPage>(find.byType(ExamDetailPage)).id,
      englishId,
    );
    expect(store.find(mathId)!.hidden, isTrue);

    await tester.tap(find.text('确认纳入'));
    await tester.pumpAndSettle();
    expect(find.byType(ExamDetailPage), findsNothing);
    expect(find.byType(ExamCenter), findsOneWidget);
    expect(store.review, isEmpty);
  });

  testWidgets('已确认但信息未补齐的条目不再算待核对，并显示待完善', (tester) async {
    final seed = _pending('英语（专项）', 840);
    final record = seed.original.revise({'start': null, 'end': null});
    final confirmed = PersonalExam(
      original: record,
      match: const AudienceMatch(Relevance.review, ['日期或考试时间不明确']),
      preference: ExamPreference(version: record.version, include: true),
    );
    await render(tester, [confirmed], initialReview: false);

    expect(confirmed.needsReview, isFalse);
    expect(find.textContaining('条待核对'), findsNothing);
    expect(find.textContaining('已确认 · 待完善'), findsWidgets);
    expect(find.text('英语（专项）'), findsWidgets);
  });
}
