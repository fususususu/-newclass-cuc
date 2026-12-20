import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../../core/models/course.dart';
import '../../core/models/schedule_data.dart';

/// A series may move or be renamed. Never match a new term by title alone.
class TaskCourse {
  const TaskCourse(this.semester, this.series, this.name);

  final String semester;
  final String series;
  final String name;

  static String _key(Course course) => sha256
      .convert(
        utf8.encode(
          course.editId.isNotEmpty
              ? course.editId
              : jsonEncode([
                  course.name,
                  course.day,
                  course.sections,
                  course.teacher,
                  course.weeks,
                  course.room,
                ]),
        ),
      )
      .toString();

  factory TaskCourse.link(ScheduleData schedule, Course course) =>
      TaskCourse(schedule.semester, _key(course), course.name);

  Course? resolve(ScheduleData? schedule) {
    if (schedule == null || semester != schedule.semester) return null;
    return schedule.courses
        .where((course) => _key(course) == series)
        .firstOrNull;
  }

  Map<String, String> toJson() => {
    'semester': semester,
    'series': series,
    'name': name,
  };

  factory TaskCourse.fromJson(Map<String, dynamic> json) => TaskCourse(
    json['semester'] as String,
    json['series'] as String,
    json['name'] as String,
  );
}

enum TaskPriority {
  low('低'),
  normal('普通'),
  high('高');

  const TaskPriority(this.label);
  final String label;
}

class TaskSubtask {
  TaskSubtask(String title, {this.done = false}) : title = title.trim() {
    if (this.title.isEmpty) throw const FormatException('子任务标题不能为空');
  }

  final String title;
  final bool done;

  Map<String, dynamic> toJson() => {'title': title, 'done': done};

  factory TaskSubtask.fromJson(Map<String, dynamic> json) =>
      TaskSubtask(json['title'] as String, done: json['done'] as bool);
}

class TaskItem {
  TaskItem({
    String? id,
    required String title,
    required this.due,
    this.note = '',
    this.course,
    this.weekly = false,
    this.completedAt,
    this.priority = TaskPriority.normal,
    Iterable<TaskSubtask> subtasks = const [],
    Iterable<String> images = const [],
    Iterable<String> documents = const [],
  }) : id = id ?? _newId(),
       title = title.trim(),
       subtasks = List.unmodifiable(subtasks),
       documents = List.unmodifiable(documents),
       images = List.unmodifiable(images) {
    if (this.id.isEmpty ||
        this.title.isEmpty ||
        due.year < 1900 ||
        due.year > 9999 ||
        (weekly && done)) {
      throw const FormatException('待办信息无效');
    }
  }

  static String _newId() {
    final random = Random.secure();
    return base64Url.encode(List.generate(18, (_) => random.nextInt(256)));
  }

  final String id;
  final String title;
  final String note;
  final TaskCourse? course;
  final DateTime due;
  final bool weekly;
  final DateTime? completedAt;
  final TaskPriority priority;
  final List<TaskSubtask> subtasks;
  final List<String> images;
  final List<String> documents;

  Iterable<String> get attachments => images.followedBy(documents);
  int get completedSteps => subtasks.where((step) => step.done).length;

  bool get done => completedAt != null;

  // The active series keeps its native ID. Each archived or missed occurrence
  // is independent, so reopening one cannot spawn another weekly series.
  TaskItem occurrence({DateTime? completed}) =>
      _copy(newId: weekly, completed: completed);

  TaskItem nextWeek() => _copy(
    repeat: true,
    resetSteps: true,
    deadline: DateTime(
      due.year,
      due.month,
      due.day + 7,
      due.hour,
      due.minute,
      due.second,
      due.millisecond,
    ),
  );

  TaskItem postponed(DateTime deadline) {
    if (done || !deadline.isAfter(due)) throw StateError('只可延后未完成待办');
    return _copy(deadline: deadline, repeat: weekly);
  }

  TaskItem _copy({
    bool newId = false,
    bool repeat = false,
    bool resetSteps = false,
    DateTime? completed,
    DateTime? deadline,
  }) => TaskItem(
    id: newId ? null : id,
    title: title,
    note: note,
    course: course,
    due: deadline ?? due,
    weekly: repeat,
    completedAt: completed,
    priority: priority,
    subtasks: resetSteps ? subtasks.map((s) => TaskSubtask(s.title)) : subtasks,
    images: images,
    documents: documents,
  );

  Map<String, dynamic> projection() => {
    'id': id,
    'title': title,
    'due': due.millisecondsSinceEpoch,
    'weekly': weekly,
  };

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'due': due.millisecondsSinceEpoch,
    'weekly': weekly,
    'completedAt': completedAt?.millisecondsSinceEpoch,
    'note': note,
    'course': course?.toJson(),
    'images': images,
    'documents': documents,
    'priority': priority.name,
    'subtasks': subtasks.map((s) => s.toJson()).toList(),
  };

  factory TaskItem.fromJson(Map<String, dynamic> json) => TaskItem(
    id: json['id'] as String,
    title: json['title'] as String,
    due: DateTime.fromMillisecondsSinceEpoch(json['due'] as int),
    weekly: json['weekly'] as bool,
    completedAt: json['completedAt'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(json['completedAt'] as int),
    note: json['note'] as String,
    course: json['course'] == null
        ? null
        : TaskCourse.fromJson(json['course'] as Map<String, dynamic>),
    images: (json['images'] as List).cast<String>(),
    documents: (json['documents'] as List? ?? const []).cast<String>(),
    priority: TaskPriority.values.byName(
      json['priority'] as String? ?? 'normal',
    ),
    subtasks: (json['subtasks'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .map(TaskSubtask.fromJson),
  );
}
