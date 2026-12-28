import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/features/settings/about_page.dart';

void main() {
  const channel = MethodChannel('newclass/native');

  testWidgets('shows author and installed version', (tester) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'appVersion') {
        return <String, dynamic>{'name': '1.8.0', 'code': 37};
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(const MaterialApp(home: AboutPage()));
    await tester.pumpAndSettle();

    expect(find.text('关于协和'), findsOneWidget);
    expect(find.text('协和'), findsOneWidget);
    expect(find.text('协和 1.8.0 (37)'), findsOneWidget);
    expect(find.text('adnogpu'), findsNothing);
    expect(find.text('GitHub 项目'), findsOneWidget);
    expect(find.text('福建师范大学协和学院'), findsOneWidget);
    expect(find.text('学生独立开发 · 第三方应用'), findsOneWidget);
  });
}
