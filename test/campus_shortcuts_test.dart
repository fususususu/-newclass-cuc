import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/features/campus/campus_screen.dart';

Future<void> _pumpCampus(WidgetTester tester, CampusTab tab) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: CampusScreen(tab: tab, onSelected: (_) {}, active: true),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('campus only has overview and services tabs', (tester) async {
    await _pumpCampus(tester, CampusTab.overview);
    expect(find.byKey(const ValueKey('campus-overview')), findsOneWidget);
    expect(find.byKey(const ValueKey('campus-services')), findsOneWidget);
    expect(find.byKey(const ValueKey('campus-identity')), findsNothing);
    expect(find.byKey(const ValueKey('campus-pickup')), findsNothing);
    // 快递取件/外卖柜卡片已从总览移除。
    expect(find.text('快递取件'), findsNothing);
    expect(find.text('外卖柜查询'), findsNothing);
    expect(find.byKey(const ValueKey('identity-pinduoduo')), findsNothing);
    expect(find.byKey(const ValueKey('identity-taobao')), findsNothing);
  });

  testWidgets('services no longer lists grades or exams', (tester) async {
    await _pumpCampus(tester, CampusTab.services);
    expect(find.text('本周课表'), findsOneWidget);
    expect(find.text('通知'), findsOneWidget);
    expect(find.text('校历'), findsOneWidget);
    expect(find.text('成绩查询'), findsNothing);
    expect(find.text('考试安排'), findsNothing);
  });
}
