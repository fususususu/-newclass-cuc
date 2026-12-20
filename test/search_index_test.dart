import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/features/calendar/calendar_data.dart';
import 'package:newclass/features/search/search_index.dart';
import 'package:newclass/features/tasks/task_model.dart';

void main() {
  final first = DateTime(2026, 9, 7);
  final now = DateTime(2026, 9, 15);
  final schedule = ScheduleData(
    semester: '2026-2027-1',
    timeModeId: 'demo',
    weekdays: ScheduleData.weekdayNames,
    slots: const [],
    courses: const [
      Course(
        name: '高等数学',
        room: 'A 301',
        teacher: '示例老师',
        day: 2,
        sections: [1, 2],
        weeks: [5, 1, 3],
      ),
      Course(name: '自习', room: 'A301', day: 3, sections: [3], weeks: []),
      Course(name: '越界课程', day: 8, sections: [1], weeks: []),
    ],
    notes: const [],
    fetchedAt: now,
  );
  final homework = TaskItem(
    title: '数学练习',
    due: now,
    subtasks: [TaskSubtask('复习导数')],
    note: '课后习题',
  );
  final entries = personalEntries(
    schedule: schedule,
    semesterStart: first,
    now: now,
    tasks: [homework],
    events: [CalendarEvent(EventKind.custom, '社团活动', now)],
  ).toList();

  test('按教师和教室组合检索并定位下次实际开课周', () {
    final result = searchEntries(entries, '  a301   示例 ');
    expect(result.single.title, '高等数学');
    expect((result.single.value as CourseMatch).week, 3);
    expect(searchEntries(entries, 'A 301').length, 2);
    expect(searchEntries(entries, '星期三').single.title, '自习');
    expect(searchEntries(entries, '越界'), isEmpty);
  });
  test('仅匹配当前输入的数据，不保存历史关键词或附件内容', () {
    expect(searchEntries(entries, '导数').single.value, same(homework));
    expect(searchEntries(entries, '课后习题', group: SearchGroup.course), isEmpty);
    expect(searchEntries(entries, '活动').single.group, SearchGroup.calendar);
    expect(searchEntries(entries, '', group: SearchGroup.task), hasLength(1));
    expect(searchEntries(const [], '课后习题'), isEmpty);
  });
  test('精确标题优先，重复搜索不改变原顺序', () {
    final original = [
      SearchEntry(SearchGroup.campus, '公用', '课表', 1),
      SearchEntry(SearchGroup.settings, '课表偏好', '', 2),
      SearchEntry(SearchGroup.course, '课表', '', 3),
    ];
    expect(searchEntries(original, '课表').map((e) => e.value), [3, 2, 1]);
    expect(original.first.value, 1);
  });
}
