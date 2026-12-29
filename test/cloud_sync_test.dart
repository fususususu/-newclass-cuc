import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/schedule/web_rows.dart';
import 'package:newclass/features/cloud/cloud_sync.dart';

void main() {
  test('web payload allowlist, weeks and semester start', () {
    final data = ScheduleData(
      semester: '2026-2027-1',
      timeModeId: '',
      weekdays: const [],
      slots: const [],
      courses: const [
        Course(
          name: 'demo',
          day: 2,
          sections: [1, 2],
          weeks: [3, 1, 3],
          timeRange: '08:00 - 09:30',
          teacher: 'private',
          note: 'not-shared',
          room: 'lab',
        ),
      ],
      notes: const ['private'],
      fetchedAt: DateTime.now(),
    );
    final rows = webRows(data, null);
    expect(rows.map((r) => r['date']), ['2026-09-01', '2026-09-15']);
    expect(rows.first.keys.toSet(), {'date', 'name', 'room', 'period', 'time'});
    expect(rows.first['time'], '08:00-09:30');
    expect(jsonEncode(rows), isNot(contains('private')));
    expect(jsonEncode(rows), isNot(contains('not-shared')));
  });
  test('one-time web login is encrypted and read-only', () async {
    final invite = base64Encode(List.filled(32, 1));
    final full = pairingFrom(invite);
    final read = full.split('.').take(2).join('.');
    expect(() => pairingFrom(read), throwsFormatException);
    final key = base64Encode(List.filled(32, 4));
    final expiry = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 119;
    expect(parseLink('cuc-login.$expiry.$key').token, cloudHash(key));
    expect(() => parseLink('cuc-login.1.$key'), throwsFormatException);
    final box = await webSeal(read, key);
    final parts = box.split('.');
    expect(parts.last.length, 144);
    final all = base64Decode(parts.last);
    final encrypted = SecretBox(
      all.sublist(0, all.length - 16),
      nonce: base64Decode(parts.first),
      mac: Mac(all.sublist(all.length - 16)),
    );
    final plain = await AesGcm.with256bits().decrypt(
      encrypted,
      secretKey: SecretKey(base64Decode(key)),
    );
    expect(jsonDecode(utf8.decode(plain)), read);
    expect(utf8.decode(plain), isNot(contains(invite)));
  });
}
