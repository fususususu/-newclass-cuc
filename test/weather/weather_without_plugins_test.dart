import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'campus_weather_test.dart' show home, monday, success;

// Keep these tests in a separate isolate. SharedPreferences.setMockInitialValues
// replaces the platform singleton, bypassing the missing-channel behavior.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // A null platform response is Flutter's MissingPluginException. Respond inside
  // the test clock so these tests never wait for a host engine or plugin.
  void missingPlugins(WidgetTester tester) {
    final messenger = tester.binding.defaultBinaryMessenger;
    for (final channel in [
      'plugins.flutter.io/shared_preferences',
      'newclass/native',
    ]) {
      messenger.setMockMessageHandler(channel, (_) async => null);
      addTearDown(() => messenger.setMockMessageHandler(channel, null));
    }
  }

  testWidgets(
    'no plugin or network needed, attribution falls back to clipboard',
    (tester) async {
      missingPlugins(tester);
      var created = 0;
      await http.runWithClient(
        () async {
          await tester.pumpWidget(home(monday));
          await tester.pumpAndSettle();
          expect(find.text('校园天气'), findsOneWidget);
          await tester.tap(find.text('校园天气'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('重试'));
          await tester.pumpAndSettle();
          expect(find.text('重试'), findsOneWidget);
        },
        () {
          created++;
          return MockClient((_) async => http.Response('', 500));
        },
      );
      expect(created, 0);
      String? copied;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = call.arguments['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester.tap(find.text('Open-Meteo.com'));
      await tester.pumpAndSettle();
      expect(copied, 'https://open-meteo.com/');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('uses live data in memory even without preferences', (
    tester,
  ) async {
    missingPlugins(tester);
    await tester.pumpWidget(
      home(monday, client: () => MockClient((_) async => success(monday))),
    );
    await tester.pumpAndSettle();
    expect(find.text('福州 · 晴 19°'), findsOneWidget);
  });
}
