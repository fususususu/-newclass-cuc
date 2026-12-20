import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/models/electricity_balance.dart';
import 'package:newclass/core/models/electricity_history.dart';
import 'package:newclass/core/models/room_ref.dart';

const _room = RoomRef(
  roomNo: '301',
  sysid: 's',
  areaid: 'a',
  districtid: 'd',
  buildid: 'b',
  floorid: '3',
  roomid: 'r',
  roomName: '301',
  buildName: '示例楼',
  floorName: '3层',
);
final _start = DateTime(2026, 11, 1, 8);
DateTime _hour(int h) => _start.add(Duration(hours: h));
ElectricityBalance _balance(int h, Object value, {RoomRef? room = _room}) =>
    ElectricityBalance(degree: '$value', fetchedAt: _hour(h), room: room);
ElectricityHistory _days(List<num> values) => values.indexed.fold(
  const ElectricityHistory(),
  (history, entry) => history.record(_balance(entry.$1 * 24, entry.$2)),
);

void main() {
  test('only the full room identity counts, a late prior-room response cannot switch it back', () {
    const empty = ElectricityHistory();
    expect(empty.roomKey, isNull);
    expect(empty.record(_balance(0, 8, room: null)), same(empty));
    final first = _days([20, 18]);
    RoomRef change(String field, String id) =>
        RoomRef.fromJson({..._room.toJson(), field: id});
    expect(
      first.record(_balance(48, 17, room: change('buildName', '新楼名'))).readings,
      hasLength(3),
    );
    for (final field in [
      'sysid',
      'areaid',
      'districtid',
      'buildid',
      'floorid',
      'roomid',
    ]) {
      final second = first.record(
        _balance(48, 4, room: change(field, 'other')),
      );
      expect(second.roomKey, isNot(first.roomKey));
      expect(second.readings.single.degree, 4);
      expect(second.lastChangedAt, isNull);
      expect(second.record(_balance(47, 16)), same(second));
    }
    expect(
      first.record(_balance(48, 7, room: change('roomid', ''))),
      same(first),
    );
  });

  test('equal readings keep both query times without creating a change', () {
    var history = _days([10]);
    history = history.record(_balance(3, '10.000000001'));
    expect(history.lastChangedAt, isNull);
    expect(history.readings.single.firstSeen, _start);
    expect(history.lastQueriedAt, _hour(3));
    history = history.record(_balance(12, '8.500')).record(_balance(21, 8.5));
    expect(history.lastChangedAt, _hour(12));
    expect(history.lastQueriedAt, _hour(21));
    expect(history.changes.single.delta, -1.5);
    for (final value in ['NaN', 'Infinity', '', 'unknown']) {
      expect(history.record(_balance(30, value)), same(history));
    }
    expect(history.record(_balance(20, 9)), same(history));
    expect(history.record(_balance(21, 3)), same(history));
    final decoded = ElectricityHistory.fromJson(
      jsonDecode(jsonEncode(history)) as Map<String, dynamic>,
    );
    expect(decoded.toJson(), history.toJson());
    expect(decoded.lastChangedAt, _hour(12));
    expect(decoded.lastQueriedAt, _hour(21));
  });

  test('capacity and malformed cache recovery', () {
    final history = _days(
      List.generate(ElectricityHistory.capacity + 2, (i) => i),
    );
    expect(history.readings.length, ElectricityHistory.capacity);
    expect(history.readings.first.degree, 2);
    final raw = jsonDecode(jsonEncode(history)) as Map<String, dynamic>;
    final rows = raw['readings'] as List;
    rows.insertAll(1, [
      null,
      23,
      {},
      rows.first,
      {...rows.first as Map, 'lastSeen': 'n/a'},
    ]);
    expect(ElectricityHistory.fromJson(raw).toJson(), history.toJson());
    expect(
      ElectricityHistory.fromJson({'roomKey': 'r', 'readings': 42}).roomKey,
      isNull,
    );
  });

  test(
    'three valid days and at least three declines required, not three queries',
    () {
      var history = const ElectricityHistory();
      for (final h in [0, 3, 9, 18, 23]) {
        history = history.record(_balance(h, 24 - h));
      }
      expect(history.estimate(_hour(23)), isNull);
      expect(history.advisory(_hour(23)), isNull);
      final sparse = _days([12, 12, 6, 2]);
      expect(sparse.estimate(_hour(72)), isNull);
      final clustered = _days([12, 12, 8])
          .record(_balance(49, 7))
          .record(_balance(72, 2));
      expect(clustered.estimate(_hour(72)), isNull);
      final regular = _days([12, 9, 6, 3]);
      final forecast = regular.estimate(_hour(72))!;
      expect(forecast.dailyUsage, 3);
      expect(forecast.weeklyUsage, 21);
      expect(forecast.remainingDays, 1);
      expect(regular.advisory(_hour(72)), contains('估算'));
      expect(regular.advisory(_hour(72)), contains('1.0 天'));
    },
  );

  test(
    'frequent duplicate polls do not inflate rates or freshen stale data',
    () {
      var history = const ElectricityHistory();
      for (var h = 0; h <= 72; h += 3) {
        history = history.record(_balance(h, 10 - 3 * (h ~/ 24)));
      }
      expect(history.estimate(_hour(72))!.dailyUsage, 3);
      expect(history.estimate(_hour(71)), isNull);
      history = history.record(_balance(120, 1));
      expect(history.isStale(_hour(120)), isTrue);
      expect(history.estimate(_hour(120)), isNull);
      expect(history.advisory(_hour(120)), isNull);
    },
  );

  test('recharge time and amount are excluded, long gaps restart evidence', () {
    var history = _days([20, 18, 40, 38, 36]);
    expect(
      history.changes.where((change) => change.possibleRecharge).single.delta,
      22,
    );
    expect(history.estimate(_hour(96))!.dailyUsage, 2);
    expect(history.advisory(_hour(96)), isNull);
    history = history.record(_balance(192, 3));
    expect(history.changes.last.missingData, isTrue);
    expect(history.advisory(_hour(192)), isNull);
    expect(history.estimate(_hour(192)), isNull);
    history = history
        .record(_balance(216, 2))
        .record(_balance(240, 1))
        .record(_balance(264, 0));
    expect(history.estimate(_hour(264))!.dailyUsage, 1);
    expect(history.estimate(_hour(264))!.remainingDays, 0);
  });

  test(
    'abnormal usage requires a distinct three-day baseline and full recent day',
    () {
      expect(_days([100, 98, 96, 78]).advisory(_hour(72)), isNull);
      final history = _days([100, 98, 96, 94, 92]);
      expect(history.advisory(_hour(96)), isNull);
      expect(
        history.record(_balance(120, 82)).advisory(_hour(120)),
        contains('异常'),
      );
      expect(
        history.record(_balance(120, 82)).advisory(_hour(120)),
        contains('估算'),
      );
      expect(history.record(_balance(120, 120)).advisory(_hour(120)), isNull);
    },
  );
}
