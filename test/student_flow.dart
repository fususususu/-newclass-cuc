import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/student/student_profile.dart';
import 'package:newclass/features/student/profile_page.dart';

Future<void> confirmSampleStudent(WidgetTester tester) async {
  await tester.pumpAndSettle();
  expect(find.byType(StudentProfilePage),findsOneWidget);
  Future<void> choose<T>(String label,String value) async {
    final button=find.widgetWithText(DropdownButtonFormField<T>,label);
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text(value).last);
    await tester.pumpAndSettle();
  }
  await choose<int>('入学年级','2026级');
  await choose<Training>('培养类型','普通本科');
  await choose<String>('所属院系','国际商学系');
  await choose<String>('所属专业','国际经济与贸易');
  await choose<int>('行政班级','2班');
  final confirm=find.text('确认学生信息');
  await tester.ensureVisible(confirm);
  await tester.pumpAndSettle();
  await tester.tap(confirm);
  await tester.pumpAndSettle();
}
