import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/features/cloud/cloud_sync.dart';

class _Store extends ChangeNotifier implements SettingsStore {
  @override
  String studentOwner = 'owner-a';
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

void main() {
  testWidgets(
    'auto backup tracks changes, deduplicates, pauses and isolates accounts',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final s = _Store()..update();
      final cloud = CloudSync.instance;
      final bodies = <String>[];
      await http.runWithClient(
        () async {
          cloud.attach(s);
          await tester.pump();
          expect(cloud.bound, isFalse);
          await cloud.bind(base64Encode(List.filled(32, 7)));
          expect(bodies, hasLength(1));
          expect(bodies.single, isNot(contains('Room A')));
          expect(bodies.single, isNot(contains('do-not-upload')));
          s.update();
          await tester.pump(const Duration(seconds: 4));
          expect(bodies, hasLength(1));
          s.room = 'Room B';
          s.update();
          s.update();
          await tester.pump(const Duration(seconds: 4));
          expect(bodies, hasLength(2));
          await cloud.setEnabled(false);
          s.room = 'Room C';
          s.update();
          await tester.pump(const Duration(seconds: 4));
          expect(bodies, hasLength(2));
          await cloud.setEnabled(true);
          await tester.pump(const Duration(seconds: 4));
          expect(bodies, hasLength(3));
          s.room = 'Room D';
          s.update();
          s.studentOwner = 'owner-b';
          s.update();
          await tester.pump(const Duration(seconds: 5));
          expect(cloud.bound, isFalse);
          expect(bodies, hasLength(3));
        },
        () => MockClient((r) async {
          bodies.add(r.body);
          return http.Response('', 201);
        }),
      );
    },
  );
}
