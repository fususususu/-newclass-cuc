import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/storage/settings_store.dart';

import 'package:newclass/features/desktop/desktop_cloud.dart';
import 'package:newclass/features/desktop/windows_sync.dart';
import 'package:newclass/data/schedule_api.dart';
import 'package:material_ui/material_ui.dart';

class _Store extends ChangeNotifier implements SettingsStore {
  @override
  String studentOwner = 'owner-a';
  @override
  String account = 'test';
  @override
  int get revision => 0;
  @override
  ScheduleData? get originalSchedule => schedule;
  int checks = 0;
  @override
  Future<String?> readScheduleCookies() async {
    checks++;
    return null;
  }

  @override
  DateTime? get semesterStart => null;
  String room = 'Room A';
  @override
  ScheduleData? schedule;
  void update() {
    schedule = ScheduleData(
      semester: '2026-2027-1',
      timeModeId: '',
      weekdays: const [],
      slots: const [],
      courses: [
        Course(
          name: 'Test course',
          day: 2,
          sections: const [1, 2],
          weeks: const [1],
          note: 'do-not-upload',
          room: room,
        ),
      ],
      notes: const [],
      fetchedAt: DateTime.now(),
    );
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeCloud extends WindowsSync {
  _FakeCloud([String account = 'sample'])
    : super(ScheduleApi(), account, [
        {'name': 'test'},
      ]) {
    enabled = true;
    key = randomKey();
    write = randomKey();
    read = randomKey();
  }
  int uploads = 0;
  bool failPost = false;
  bool failSave = false;
  @override
  Future<void> save() async {
    if (failSave) throw const FormatException('disk');
  }

  @override
  Future<void> post(String path, Map<String, Object> body) async {
    expectSync(path, 'publish');
    expectSync(body.toString(), isNot(contains('do-not-upload')));
    expectSync(body.keys.toSet(), {
      'read',
      'box',
      if (studentId != null) 'studentId',
    });
    expectSync(body['studentId'], studentId);
    uploads++;
    if (failPost) throw const FormatException('offline');
  }
}

void main() {
  test('keep newly saved pairing after lost acknowledgement and retry once manually', () async {
    final c = _FakeCloud()
      ..key = ''
      ..enabled = false
      ..failPost = true;
    final invite = randomKey();
    await expectLater(
      c.handle('/enable', {'invite': invite}),
      throwsFormatException,
    );
    expect(c.write, invite);
    expect(c.enabled, isTrue);
    final read = c.read;
    expect(c.last, isEmpty);
    c.failPost = false;
    await c.publish();
    await c.publish();
    expect(c.read, read);
    expect(c.uploads, 2);
    expect(c.message, contains('无变化'));
    c.close();
  });
  test(
    'empty schedule and failed local save cannot mark backup as complete',
    () async {
      final c = _FakeCloud()..rows = [];
      await expectLater(c.publish(), throwsFormatException);
      expect(c.uploads, 0);
      c.rows = [
        {'name': 'test'},
      ];
      c.failSave = true;
      await expectLater(c.publish(), throwsFormatException);
      expect(c.last, isEmpty);
      expect(c.when, isEmpty);
      c.close();
    },
  );
  testWidgets(
    'backup works without a school session and preserves the warning',
    (tester) async {
      final s = _Store()..update();
      final cloud = DesktopCloud()..attach(s);
      final backend = _FakeCloud();
      cloud.pc = backend;
      await cloud.run('sync');
      expect(cloud.schoolNotice, isNotNull);
      await cloud.run('backup');
      await cloud.run('backup');
      expect(backend.uploads, 1);
      expect(s.checks, 1);
      expect(cloud.schoolNotice, isNotNull);
      cloud.dispose();
    },
  );
  test('upgrade labels one snapshot and keeps leading zeros', () async {
    final cloud = _FakeCloud(' 00123456 ')..last = digest('[]');
    expect(cloud.studentId, '00123456');
    await cloud.publish();
    await cloud.publish();
    expect(cloud.uploads, 1);
    expect(_FakeCloud('../bad').studentId, isNull);
  });
  testWidgets(
    'desktop binds one timer, deduplicates, preserves expired login status and disarms old store',
    (tester) async {
      final store = _Store()..update();
      final c = DesktopCloud()..attach(store);
      final backend = _FakeCloud();
      c.pc = backend;
      c.attach(store);
      await tester.pump(const Duration(seconds: 3));
      expect(
        backend.uploads,
        1,
        reason: "state=${c.state},busy=${c.busy},active=${backend.enabled}",
      );
      store.update();
      await tester.pump(const Duration(seconds: 3));
      expect(
        backend.uploads,
        1,
        reason: "state=${c.state},busy=${c.busy},active=${backend.enabled}",
      );
      store.room = 'Room B';
      store.update();
      await tester.pump(const Duration(seconds: 3));
      expect(backend.uploads, 2);
      await tester.pump(const Duration(minutes: 15));
      expect(store.checks, 1);
      expect(c.schoolNotice, isNotNull);
      await c.run('qr');
      await c.run('cancel');
      expect(c.schoolNotice, isNotNull);
      final other = _Store()..studentOwner = 'other';
      c.attach(other);
      store.update();
      expect(c.pc, isNull);
      c.dispose();
      await tester.pump(const Duration(minutes: 16));
      expect(other.checks, 0);
    },
  );
  testWidgets('Windows QR dialog renders and cancels without a live account', (
    tester,
  ) async {
    final s = _Store()..update();
    final c = DesktopCloud.instance..attach(s);
    c.pc = _FakeCloud()..last = 'fixture';
    await tester.pumpWidget(const MaterialApp(home: DesktopCloudPage()));
    expect(find.text('刷新教务课表并备份'), findsOneWidget);
    await tester.ensureVisible(find.text('仅备份本机课表'));
    await tester.tap(find.text('仅备份本机课表'));
    await tester.pumpAndSettle();
    expect(s.checks, 0);
    expect((c.pc! as _FakeCloud).uploads, 1);
    expect(c.state, '已加密备份 1 次课');
    await tester.drag(find.byType(ListView), const Offset(0, 500));
    await tester.pumpAndSettle();
    expect(find.textContaining('已加密备份 1 次课'), findsOneWidget);
    await tester.ensureVisible(find.text('授权其他设备'));
    await tester.tap(find.text('授权其他设备'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);
    expect(find.text('手机扫码授权'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(c.pc?.challenge, isNull);
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });
}
