import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/data/schedule_api.dart';
import 'package:newclass/data/schedule_service.dart';
import 'package:newclass/features/cloud/sync_timetable.dart';
import 'package:newclass/features/cloud/sync_transport.dart';

import 'fakes.dart';

class _School extends ScheduleApi {
  bool reject = true, offline = false;
  @override
  Future<void> login({
    required String username,
    required String password,
    required String captchaUid,
    required String answer,
  }) async {
    if (reject) throw const PasswordRejectedException();
  }

  @override
  Future<ScheduleData> fetchSchedule({bool silent = false}) async {
    if (offline) throw const ScheduleNetworkException('offline');
    return data();
  }
}

ScheduleData data() => ScheduleData(
  semester: '2026-2027-1',
  timeModeId: 'cuc',
  weekdays: ScheduleData.weekdayNames,
  slots: const [
    ScheduleSlot(label: '1,2节', sections: [1, 2], timeRange: '08:20-10:00'),
  ],
  courses: const [
    Course(
      name: 'QA',
      day: 5,
      sections: [1, 2],
      weeks: [1, 2],
      room: 'Room 0',
      note: 'local private',
      teacher: 'local teacher',
    ),
  ],
  notes: const [],
  fetchedAt: DateTime.now(),
);

class _PlatformProbe extends SyncTransport {
  _PlatformProbe(String platform)
    : super(
        Uri.parse('https://example.test'),
        const SyncKeys('test', 'test'),
        'device',
        platform,
      );
  @override
  Future<Document> request(String route, [Document? body]) async {
    expect(route, 'devices');
    return body!;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Flutter iOS registers with the lowercase server platform identifier',
    () async {
      final transport = _PlatformProbe('iOS');
      addTearDown(transport.close);
      expect((await transport.register())['platform'], 'ios');
    },
  );
  late SettingsStore store;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = SettingsStore(
      await SharedPreferences.getInstance(),
      FakeCredentialStore(),
    );
    await store.load();
    await store.saveSetup(account: '9900000001', password: 'fixture');
  });
  test('only successful school login and fetch unlock sync; account and credential changes invalidate it', () async {
    final api = _School();
    final service = ScheduleService(
      store: store,
      widgets: WidgetPublisher(enabled: false),
      apiFactory: () => api,
    );
    Future<void> login() async {
      await service.begin();
      try {
        await service.loginAndSync(
          challenge: CaptchaChallenge(uid: 'mock', imageBytes: Uint8List(0)),
          answer: 'test',
        );
      } finally {
        await service.end();
      }
    }

    expect(store.cloudLoginVerified, false);
    await expectLater(login(), throwsA(isA<PasswordRejectedException>()));
    expect(store.cloudLoginVerified, false);
    api.reject = false;
    api.offline = true;
    await expectLater(login(), throwsA(isA<ScheduleNetworkException>()));
    expect(store.cloudLoginVerified, false);
    api.offline = false;
    await login();
    expect(store.cloudLoginVerified, true);
    await store.updatePassword('changed');
    expect(store.cloudLoginVerified, false);
    await login();
    expect(store.cloudLoginVerified, true);
    await store.updateAccount('9900000002', password: 'other');
    expect(store.cloudLoginVerified, false);
  });
  test('portable schedule excludes private notes, restores changed rows without replacing school cache', () async {
    await store.saveSchedule(data());
    final raw = store.originalSchedule;
    final doc = timetableDocument(store);
    expect(jsonEncode(doc), isNot(contains('local private')));
    expect(jsonEncode(doc), isNot(contains('local teacher')));
    doc['rows'][0]['room'] = 'New room';
    await store.restoreCloudEdits(
      editsForCloud(store, doc),
      DateTime.parse(doc['start']),
      store.revision,
    );
    expect(identical(store.originalSchedule, raw), true);
    expect(timetableDocument(store), doc);
    expect(store.schedule!.courses.first.note, 'local private');
    expect(
      () => editsForCloud(store, {...doc, 'term': 'wrong'}),
      throwsA(isA<SyncFailure>()),
    );
  });
  test('revision rules reject rollback, distinguish remote-only and competing changes', () {
    SyncAction choose(int v, String local) => chooseSync(
      base: 2,
      latest: v,
      previous: 'clean',
      local: local,
      remote: 'cloud',
      fresh: false,
    );
    expect(choose(2, 'edit'), SyncAction.upload);
    expect(choose(3, 'clean'), SyncAction.download);
    expect(choose(3, 'edit'), SyncAction.conflict);
    expect(choose(3, 'cloud'), SyncAction.same);
    expect(() => choose(1, 'edit'), throwsA(isA<SyncFailure>()));
  });
  test(
    're-login with an unchanged local copy restores the new remote version',
    () {
      SyncAction afterLogin(String? previous, String local, bool fresh) =>
          chooseSync(
            base: 0,
            latest: 3,
            previous: previous,
            local: local,
            remote: 'web-b',
            fresh: fresh,
          );
      expect(afterLogin('win-a', 'win-a', false), SyncAction.download);
      expect(afterLogin('win-a', 'offline-edit', false), SyncAction.conflict);
      expect(afterLogin('win-a', 'other', true), SyncAction.conflict);
      expect(afterLogin(null, 'new-install', true), SyncAction.download);
      expect(afterLogin(null, 'unsaved', false), SyncAction.conflict);
    },
  );
  test('encrypted envelope binds the data category and revision', () async {
    final keys = SyncKeys('fixture', base64Encode(List.filled(32, 7)));
    final box = await keys.seal('tasks', 4, {'name': 'private'});
    expect(await keys.open('tasks', 4, box), {'name': 'private'});
    await expectLater(keys.open('tasks', 5, box), throwsA(isA<SyncFailure>()));
    await expectLater(keys.open('exams', 4, box), throwsA(isA<SyncFailure>()));
  });
}
