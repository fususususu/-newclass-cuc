import '../../core/models/course.dart';
import '../../core/models/schedule_data.dart';
import '../calendar/calendar_data.dart';
import '../tasks/task_model.dart';

enum SearchGroup {
  course('课程'),
  task('作业'),
  calendar('校历'),
  campus('校园'),
  settings('设置');

  const SearchGroup(this.label);
  final String label;
}

String _normalize(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'\s+'), '');

class SearchEntry<T extends Object> {
  SearchEntry(
    this.group,
    this.title,
    this.subtitle,
    this.value, [
    String extra = '',
  ]) : _title = _normalize(title),
       _text = _normalize('$title $subtitle $extra');

  final SearchGroup group;
  final String title;
  final String subtitle;
  final T value;
  final String _title, _text;
}

List<SearchEntry> searchEntries(
  Iterable<SearchEntry> entries,
  String query, {
  SearchGroup? group,
}) {
  final terms = query.trim().toLowerCase().split(RegExp(r'\s+'));
  final whole = terms.join();
  final exact = <SearchEntry>[],
      prefix = <SearchEntry>[],
      rest = <SearchEntry>[];
  for (final entry in entries) {
    if (group != null && group != entry.group) continue;
    if (!terms.every(entry._text.contains)) continue;
    if (entry._title == whole) {
      exact.add(entry);
    } else if (entry._title.startsWith(whole)) {
      prefix.add(entry);
    } else {
      rest.add(entry);
    }
  }
  return [...exact, ...prefix, ...rest];
}

typedef CourseMatch = ({Course course, int week});

Iterable<SearchEntry> personalEntries({
  required ScheduleData? schedule,
  required DateTime? semesterStart,
  required DateTime now,
  required Iterable<TaskItem> tasks,
  required Iterable<CalendarEvent> events,
}) sync* {
  if (schedule != null) {
    final start =
        semesterStart ?? SemesterCalendar.defaultStart(schedule.semester);
    final current = SemesterCalendar.weekForDate(now, start);
    final maxWeek = schedule.maxWeek;
    const aliases = {
      '高等数学': '高数',
      '大学英语': '大英',
      '大学物理': '大物',
      '线性代数': '线代',
      '概率论与数理统计': '概率统计',
    };
    for (final c in schedule.courses) {
      if (c.day < 1 || c.day > 7) continue;
      final weeks = c.weeks.where((w) => w >= 1 && w <= maxWeek).toList()
        ..sort();
      final shorthand = aliases.entries
          .where((a) => c.name.contains(a.key))
          .map((a) => a.value)
          .join(' ');
      if (weeks.isEmpty && c.weeks.isNotEmpty) continue;
      final week = weeks.isEmpty
          ? current.clamp(1, maxWeek)
          : weeks.where((w) => w >= current).firstOrNull ?? weeks.last;
      final slot = '周${'一二三四五六日'[c.day - 1]} ${c.periodLabel}';
      yield SearchEntry<CourseMatch>(
        SearchGroup.course,
        c.name,
        [
          slot,
          c.room,
          c.teacher,
          weeks.isEmpty ? '每周' : '第${weeks.join('、')}周',
        ].where((e) => e.isNotEmpty).join(' · '),
        (course: c, week: week),
        '$shorthand ${c.timeRange} ${ScheduleData.weekdayNames[c.day - 1]} ${c.note}',
      );
    }
  }
  final sorted = tasks.toList()
    ..sort(
      (a, b) => a.done == b.done
          ? a.due.compareTo(b.due)
          : a.done
          ? 1
          : -1,
    );
  for (final item in sorted) {
    final deadline =
        '${item.due.month}月${item.due.day}日 ${item.due.hour.toString().padLeft(2, '0')}:${item.due.minute.toString().padLeft(2, '0')}';
    yield SearchEntry<TaskItem>(
      SearchGroup.task,
      item.title,
      [
        if (item.course != null) item.course!.name,
        deadline,
        item.done ? '已完成' : '待完成',
      ].join(' · '),
      item,
      '${item.note} ${item.subtasks.map((e) => e.title).join(' ')}',
    );
  }
  for (final event in events) {
    yield SearchEntry<CalendarEvent>(
      SearchGroup.calendar,
      event.label,
      '${dateKey(event.date)} · ${event.status(now)}',
      event,
    );
  }
}
