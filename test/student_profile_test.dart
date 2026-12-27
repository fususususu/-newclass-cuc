import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/student/student_profile.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/features/student/profile_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

const example = StudentProfile(
  year: 2026,
  training: Training.regular,
  department: '国际商学系',
  major: '国际经济与贸易',
  classNo: 2,
);
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('招生年级、类型与班级联动，保留三位学号', () {
    expect(
      Admissions.majors(2026, Training.transfer, '管理学系'),
      contains('物流管理'),
    );
    expect(
      Admissions.majors(2025, Training.transfer, '管理学系'),
      isNot(contains('物流管理')),
    );
    expect(Admissions.majors(2026, Training.transfer, '国际商学系'), ['国际商务']);
    expect(
      Admissions.majors(2024, Training.regular, '国际商学系'),
      contains('会展经济与管理'),
    );
    expect(
      Admissions.majors(2025, Training.regular, '国际商学系'),
      isNot(contains('会展经济与管理')),
    );
    expect(
      Admissions.majors(2026, Training.regular, '信息技术系'),
      contains('数据科学'),
    );
    expect(Admissions.classes(2026, Training.regular, example.major), [1, 2]);
    for (final entry in Admissions.knownClasses.keys) {
      final parts = entry.split('/');
      final y = int.parse(parts.first);
      final t = Training.values.byName(parts[1]);
      expect(
        Admissions.faculties(y, t).expand((d) => Admissions.majors(y, t, d)),
        contains(parts.last),
        reason: entry,
      );
    }
    expect(StudentProfile.serial(' 00005 '), '005');
    expect(StudentProfile.serial('00105'), '105');
    expect(StudentProfile.serial('a05'), isNull);
    expect(
      StudentProfile.decode(jsonEncode(example))!.summary,
      example.summary,
    );
    expect(StudentProfile.decode('broken'), isNull);
  });

  test('旧用户可以跳过，切换账号和异步返回都不会串画像', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final credentials = FakeCredentialStore()
      ..account = '00105'
      ..password = 'x';
    final original = SettingsStore(prefs, credentials);
    await original.load();
    expect(original.promptForStudent, isTrue);
    await original.saveStudent(null, ownerRevision: original.revision);
    expect(original.isConfigured, isTrue);
    final store = SettingsStore(prefs, credentials);
    await store.load();
    expect(store.promptForStudent, isFalse);
    final revision = store.revision;
    await store.saveStudent(example, ownerRevision: revision);
    expect(
      prefs.getString('student.v1.${store.studentOwner}'),
      isNot(contains('00105')),
    );
    await store.saveSetup(account: '02105', password: 'y');
    expect(store.student, isNull);
    expect(store.promptForStudent, isTrue);
    await expectLater(
      store.saveStudent(example, ownerRevision: revision),
      throwsStateError,
    );
    await store.saveSetup(account: '00105', password: 'x');
    expect(store.student!.summary, example.summary);
  });

  testWidgets('档案页不推算班级，切换培养类型清空院系专业', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: StudentProfilePage(account: '00105', initial: example),
      ),
    );
    expect(find.textContaining('105 ·'), findsOneWidget);
    await tester.tap(find.text('普通本科').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('专升本').last);
    await tester.pumpAndSettle();
    expect(find.text('国际经济与贸易'), findsNothing);
    expect(find.text('尚未确定'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
