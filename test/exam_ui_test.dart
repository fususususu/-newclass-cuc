import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/exams/exam_record.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/student/audience_matcher.dart';
import 'package:newclass/features/campus/campus_map.dart';
import 'package:newclass/features/exams/academic_store.dart';
import 'package:newclass/features/exams/exam_center.dart';
import 'package:newclass/features/exams/exam_detail.dart';
import 'package:newclass/features/notices/notices.dart';
import 'package:newclass/features/notices/notices_screen.dart';
import 'package:newclass/features/notices/notice_insights.dart';
import 'package:newclass/core/student/student_numbers.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

final _now = DateTime(2026, 12, 28, 9);
PersonalExam _example({bool pending = false}) => PersonalExam(
  original: ExamRecord(
    course: pending ? '英语（专项）' : '高等数学Ⅱ(A)',
    term: '2026-2027学年第一学期',
    kind: pending ? ExamKind.retake : ExamKind.normal,
    day: DateUtils.dateOnly(_now),
    time: pending ? null : (start: 570, end: 690),
    session: pending ? '下午' : '上午',
    room: pending ? '待定' : 'B2-301',
    audience: pending ? '重修7人' : '26国贸2班93–140号',
    source: 'https://cuc.fjnu.edu.cn/jw/2026/1216/c777a46901/page.htm',
    updated: _now,
  ),
  match: AudienceMatch(pending ? Relevance.review : Relevance.related, [
    pending ? '未列本人学号' : '尾号105 位于 93–140 ✓',
  ]),
  preference: const ExamPreference(),
);

class _Local extends AcademicStore {
  _Local(super.settings, {this.extra = const []}) : super(clock: () => _now);
  final List<PersonalExam> extra;
  final examples = [_example(), _example(pending: true)];
  final post = inspectNotice(
    const NoticeItem(
      sourceId: 'jw',
      title: '体育选课',
      url: 'https://cuc.fjnu.edu.cn/jw/2026/1221/c777a47034/page.htm',
    ),
    const NoticeBody(
      paragraphs: ['参加对象：2026级国贸', '第一轮选课时间：2026年12月25日13:00至23:00。'],
      attachments: {},
      images: [],
    ),
    StudentNumbers(List.filled(32, 12)),
    _now,
  );
  @override
  bool get ready => true;
  @override
  List<PersonalExam> get exams => [...examples, ...extra];
  @override
  Map<String, PersonalNotice> get notices => {
    '47034': PersonalNotice(
      post,
      const AudienceMatch(Relevance.related, ['专业一致']),
      null,
      false,
    ),
  };
  @override
  Future<void> refresh({bool manual = false, List<NoticeItem>? listed}) async {}
}

void main() {
  late SettingsStore settings;
  late _Local local;
  Future<void> render(
    WidgetTester tester,
    Widget child, {
    Size size = const Size(390, 844),
    List<PersonalExam> extra = const [],
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues({});
    settings = SettingsStore(
      await SharedPreferences.getInstance(),
      FakeCredentialStore(),
    );
    await settings.saveSetup(account: '000105', password: 'test');
    local = _Local(settings, extra: extra);
    addTearDown(() {
      local.dispose();
      settings.dispose();
    });
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsStore>.value(value: settings),
          ChangeNotifierProvider<AcademicStore>.value(value: local),
        ],
        child: MaterialApp(home: Scaffold(body: child)),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('学习入口显示倒计时，详情只显示已知信息并跳转到可核实的河西楼栋', (tester) async {
    await render(tester, StudyExamEntry(now: _now));
    expect(find.textContaining('还有 30 分钟'), findsOneWidget);
    await tester.tap(find.textContaining('个人考试中心'));
    await tester.pumpAndSettle();
    expect(find.byType(ExamCenter), findsOneWidget);
    await tester.tap(find.text('高等数学Ⅱ(A)').first);
    await tester.pumpAndSettle();
    expect(find.byType(ExamDetailPage), findsOneWidget);
    expect(find.textContaining('座位  待确认'), findsOneWidget);
    expect(find.textContaining('楼层  待确认'), findsOneWidget);
    expect(find.textContaining('120 分钟'), findsOneWidget);
    await tester.ensureVisible(find.text('查看河西B2楼'));
    await tester.tap(find.text('查看河西B2楼'));
    await tester.pumpAndSettle();
    expect(find.byType(CampusMapPage), findsOneWidget);
    expect(find.byKey(const ValueKey('campus-marker')), findsOneWidget);
  });
  testWidgets('今日与周课表有时间考场，没有待核对条目', (tester) async {
    await render(
      tester,
      Column(
        children: [
          ExamAgendaStrip(now: _now),
          ExamAgendaStrip(now: _now, weekStart: DateUtils.dateOnly(_now)),
        ],
      ),
    );
    expect(find.textContaining('09:30–11:30 · B2-301'), findsNWidgets(2));
    expect(find.textContaining('高等数学'), findsNWidgets(2));
    expect(find.textContaining('英语'), findsNothing);
  });
  testWidgets('今日课表追加近期考试入口', (tester) async {
    final future = PersonalExam(
      original: ExamRecord(
        course: '数据结构',
        term: '2026-2027学年第一学期',
        kind: ExamKind.normal,
        day: DateUtils.dateOnly(_now).add(const Duration(days: 2)),
        time: (start: 840, end: 960),
        session: '下午',
        room: 'B2-301',
        audience: '26国贸2班',
        source: 'https://cuc.fjnu.edu.cn/jw/2026/1216/c777a46901/page.htm',
        updated: _now,
      ),
      match: const AudienceMatch(Relevance.related, ['专业一致']),
      preference: const ExamPreference(),
    );
    await render(tester, ExamAgendaStrip(now: _now), extra: [future]);
    expect(find.text('近期考试'), findsOneWidget);
    expect(find.text('数据结构'), findsOneWidget);
    expect(find.text('全部'), findsOneWidget);
    expect(find.textContaining('高等数学'), findsOneWidget);
    expect(find.textContaining('英语'), findsNothing);
  });
  testWidgets('待核对入口与手动添加在小屏可用', (tester) async {
    await render(
      tester,
      const ExamCenter(initialReview: true),
      size: const Size(320, 568),
    );
    await tester.scrollUntilVisible(
      find.text('英语（专项）'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('未列本人学号'), findsWidgets);
    await tester.tap(find.text('添加考试'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('保存考试'));
    await tester.pumpAndSettle();
    expect(find.text('保存考试').hitTestable(), findsOneWidget);
    await tester.tap(find.text('保存考试'));
    await tester.pumpAndSettle();
    expect(find.text('请输入课程名称'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('通知详情缓存支持离线核对和自选待办，不会自动报名', (tester) async {
    await render(
      tester,
      Builder(builder: (_) => NoticeDetailScreen(item: local.post.item)),
    );
    expect(find.textContaining('选课 · 确定相关'), findsOneWidget);
    expect(find.textContaining('为第一轮创建待办'), findsOneWidget);
    expect(find.textContaining('23:00'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
