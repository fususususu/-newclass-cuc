import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/theme/app_theme.dart';

void main() {
  test('page transitions are instant on every platform', () {
    for (final theme in [AppTheme.light(), AppTheme.dark()]) {
      for (final builder in theme.pageTransitionsTheme.builders.values) {
        expect(builder.transitionDuration, Duration.zero);
        expect(builder.reverseTransitionDuration, Duration.zero);
      }
    }
  });

  testWidgets('pushed page lands in one frame with no fade ghosting', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const Scaffold(body: Text('next')),
                ),
              ),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pump();
    expect(find.text('next'), findsOneWidget);
    expect(find.byType(FadeTransition), findsNothing);
  });
}
