import 'package:campus_bridge/campus_bridge.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/background/background_tasks_io.dart';
import 'package:newclass/features/settings/diagnostics.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;
  const native = MethodChannel('newclass/native');
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    SharedPreferences.setMockInitialValues({});
    messenger.setMockMethodCallHandler(native, (call) async {
      if (call.method == 'backgroundDiagnostics') {
        return {'backgroundRefresh': true};
      }
      return true;
    });
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    backgroundChannel.setMethodCallHandler(null);
    messenger.setMockMethodCallHandler(native, null);
  });

  test('missing iOS bridge degrades without breaking initialization', () async {
    messenger.setMockMethodCallHandler(backgroundChannel, null);
    await initIOSBackgroundRefresh();
  });

  testWidgets('iOS diagnostics report native scheduling, no WorkManager', (
    tester,
  ) async {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await tester.pumpWidget(const MaterialApp(home: DiagnosticsPage()));
    await tester.pumpAndSettle();
    expect(find.text('后台 App 刷新'), findsWidgets);
    expect(find.textContaining('WorkManager'), findsNothing);
  });
}
