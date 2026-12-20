import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/data/idle_classroom.dart';
import 'package:newclass/data/schedule_api.dart';

const _slots = [
  ScheduleSlot(label: '', sections: [1, 2], timeRange: '08:00-09:40'),
  ScheduleSlot(label: '', sections: [3, 4], timeRange: '10:00-11:35'),
];

Map _room(String name, [Object? seats, String? period]) => {
  'classroomname': name,
  'classroomnumber': 'K-$name',
  'seatnumber': seats,
  'idletime': period,
};

Map _building(String name, List rooms) => {
  'teachingBuildingName': name,
  'classroomList': rooms,
};

void main() {
  test('仅接受教务返回的节次和有效截止日期，支持明确的快捷时段', () {
    final day = DateTime(2026, 2, 3);
    final options = ClassroomOptions.parse(
      [
        for (final n in ['03', '01', '02', null, 3, 0, 100, 'x'])
          {'nodeName': n},
      ],
      [
        {'endDate': '2026-2-08 00:00:00'},
      ],
    );
    expect(options.nodes, [1, 2, 3]);
    expect(options.lastDate, DateTime(2026, 2, 8));
    expect(classroomDate(day), '2026-2-03');
    expect(classroomToday(DateTime.utc(2026, 2, 2, 16)), day);
    for (final node in ['0101', '0103', 'M', 'A', 'E', 'allday']) {
      options.validate(day, options.lastDate!, node);
    }
    for (final node in ['0104', '0301', '0000', '0102小节', '1-3', '自定义']) {
      expect(
        () => options.validate(day, day, node),
        throwsA(isA<ScheduleException>()),
      );
    }
    for (final invalid in [DateTime(2026, 2, 2), DateTime(2026, 2, 9)]) {
      expect(
        () => options.validate(day, invalid, 'M'),
        throwsA(isA<ScheduleException>()),
      );
    }
  });

  test('无元数据时允许当日已知查询，拒绝虚构的截止日与节次', () {
    final options = ClassroomOptions.parse([], [
      {'endDate': '2026-02-30'},
    ]);
    final today = DateTime(2026, 2, 1);
    expect(options.lastDate, isNull);
    options.validate(today, today, '0102');
    expect(
      () => options.validate(today, today, '0304'),
      throwsA(isA<ScheduleException>()),
    );
    expect(
      () => options.validate(today, DateTime(2026, 2, 2), '0102'),
      throwsA(isA<ScheduleException>()),
    );
    expect(classroomRange(9, 10), '0910');
    expect(classroomPeriodLabel('0910小节'), '第 9–10 节');
    expect(classroomPeriodLabel('0101'), '第 1 节');
  });

  test('默认时段按北京时间和实际作息定位，没有对应课节时选择快捷时段', () {
    expect(currentClassroomPeriod(DateTime.utc(2026, 1, 1, 0), _slots), '0102');
    expect(
      currentClassroomPeriod(DateTime.utc(2026, 1, 1, 2, 30), _slots),
      '0304',
    );
    expect(
      currentClassroomPeriod(DateTime.utc(2026, 1, 1, 3, 35), _slots),
      'M',
    );
    expect(currentClassroomPeriod(DateTime.utc(2026, 1, 1, 5), []), 'A');
    expect(currentClassroomPeriod(DateTime.utc(2026, 1, 1, 11), []), 'E');
  });

  test('按完整节次累计，不填补课间或未知时长', () {
    expect(classroomMinutes('0104小节', _slots), 195);
    expect(classroomMinutes('0304小节', _slots), 95);
    expect(classroomMinutes('8:05-09:45', []), 100);
    for (final invalid in [
      '0101',
      '0106',
      '0100',
      '25:10-26:20',
      '18:00-08:00',
      '全天',
      '',
    ]) {
      expect(classroomMinutes(invalid, _slots), isNull);
    }
    expect(classroomMinutes('0102', ScheduleSlot.fallback), isNull);
    expect(classroomMinutes('0104', _slots.reversed.toList()), isNull);
  });

  test('楼层由教室名推算，保留未知和零容量，忽略坏行与重复行', () {
    final rooms = IdleClassroom.parse([
      null,
      _building('甲', [
        for (final name in [
          '1316',
          '笃行楼224',
          '敏行楼B101',
          'IM201',
          '一食堂三楼',
          '明道楼1楼乒乓球室',
          '大厅',
          '大厅',
        ])
          _room(name, 0),
        null,
        {},
      ]),
    ], []);
    expect(rooms.map((r) => r.floor), [3, 2, 1, 2, 3, 1, null]);
    expect(rooms.every((r) => r.seats == null), isTrue);
    expect(filterClassrooms(rooms, minSeats: 1), isEmpty);
    expect(IdleClassroom.parse([], []), isEmpty);
    expect(IdleClassroom.parse([_building('乙', [])], []), isEmpty);
    expect(
      () => IdleClassroom.parse([{}], []),
      throwsA(isA<ScheduleException>()),
    );
  });

  test('联合筛选教学楼、楼层、搜索、容量、时段和收藏，再按已知时长和容量推荐', () {
    final rooms = IdleClassroom.parse([
      _building('甲', [
        _room('A201', 80, '0102小节'),
        _room('A202', '60', '0104小节'),
        _room('A101', 100, '0102小节'),
      ]),
      _building('乙', [_room('A201', 200)]),
    ], _slots);
    expect(filterClassrooms(rooms).map((r) => r.name), [
      'A202',
      'A101',
      'A201',
      'A201',
    ]);
    final saved = {rooms.first.id, rooms.last.id};
    expect(filterClassrooms(rooms, favorites: saved).first, rooms.first);
    expect(
      filterClassrooms(
        rooms,
        search: ' k-a20 ',
        building: '甲',
        floor: 2,
        minSeats: 80,
        period: '0102小节',
        favorites: saved,
        favoritesOnly: true,
      ),
      [rooms.first],
    );
    expect(filterClassrooms(rooms, search: '甲', floor: 1), [rooms[2]]);
    expect(
      filterClassrooms(
        rooms,
        period: '0104小节',
        favorites: saved,
        favoritesOnly: true,
      ),
      isEmpty,
    );
  });
}
