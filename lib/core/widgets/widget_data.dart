import 'dart:convert';

import 'package:home_widget/home_widget.dart';

import '../models/course.dart';
import '../models/schedule_data.dart';
import 'ios_widgets.dart';
import 'widget_bridge.dart';

class ScheduleWidgetData {
  const ScheduleWidgetData._();

  static Map<String, dynamic> build({
    required ScheduleData? schedule,
    required DateTime? semesterStart,
    required DateTime now,
  }) {
    if (schedule == null) {
      return {'state': 'unsynced'};
    }
    final start =
        semesterStart ?? SemesterCalendar.defaultStart(schedule.semester);
    final week = SemesterCalendar.weekForDate(now, start);
    return {
      'state': 'synced',
      'semester': schedule.semester,
      'semesterStart': _isoDate(start),
      'week': week,
      'maxWeek': schedule.maxWeek,
      'fetchedAt': schedule.fetchedAt.millisecondsSinceEpoch,
      'slotStarts': [
        for (final slot in schedule.slots)
          if (slot.sections.isNotEmpty) slot.sections.first,
      ],
      'courses': schedule.courses
          .map(
            (course) => {
              'name': course.name,
              'room': course.room,
              'teacher': course.teacher,
              if (course.colorValue != null) 'color': course.colorValue,
              'day': course.day,
              'start': course.startSection,
              'end': course.endSection,
              'section': course.timeLabel,
              'time': course.timeLabel.isNotEmpty
                  ? course.timeLabel
                  : course.timeRange,
              'startTime': _startTime(course.timeRange),
              'endTime': _endTime(course.timeRange),
              'weeks': course.weeks,
            },
          )
          .toList(),
    };
  }

  static String _startTime(String timeRange) {
    final parts = timeRange.split('-');
    if (parts.length != 2) return '';
    final start = parts[0].trim();
    return RegExp(r'^\d{1,2}:\d{2}$').hasMatch(start) ? start : '';
  }

  static String _endTime(String timeRange) {
    final parts = timeRange.split('-');
    if (parts.length != 2) return '';
    final end = parts[1].trim();
    return RegExp(r'^\d{1,2}:\d{2}$').hasMatch(end) ? end : '';
  }

  static String _isoDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';
}

class WidgetPublisher {
  WidgetPublisher({this.enabled = true});

  static const scheduleKey = 'today_schedule_json';
  static const scheduleProvider = 'TodayScheduleWidgetProvider';
  static const androidPackage = 'com.cuc.newclass';

  final bool enabled;

  Future<void> publishSchedule({
    required ScheduleData? schedule,
    required DateTime? semesterStart,
    DateTime? now,
  }) => _publish(
    scheduleKey,
    ScheduleWidgetData.build(
      schedule: schedule,
      semesterStart: semesterStart,
      now: now ?? DateTime.now(),
    ),
    scheduleProvider,
  );

  Future<void> publishAll({
    required ScheduleData? schedule,
    required DateTime? semesterStart,
    DateTime? now,
  }) => publishSchedule(
    schedule: schedule,
    semesterStart: semesterStart,
    now: now,
  );

  Future<void> setError(bool failed) async {
    if (!enabled) return;
    try {
      if (IOSWidgetBridge.isIOS) {
        await IOSWidgetBridge.publish('schedule_error', jsonEncode(failed));
        return;
      }
      await HomeWidget.saveWidgetData<bool>('schedule_error', failed);
      if (failed) {
        await HomeWidget.updateWidget(
          qualifiedAndroidName: '$androidPackage.widget.$scheduleProvider',
        );
      }
    } catch (_) {
      // Non-Android builds have no widget host.
    }
  }

  Future<bool> pinSchedule() => _pin(scheduleProvider);

  Future<bool> _pin(String provider) async {
    if (!enabled) return false;
    try {
      return await requestWidgetPin(
        provider: provider,
        qualifiedProvider: '$androidPackage.widget.$provider',
      );
    } catch (_) {
      return false;
    }
  }

  Future<void> _publish(
    String key,
    Map<String, dynamic> data,
    String provider,
  ) async {
    if (!enabled) return;
    try {
      await publishWidgetData(
        key: key,
        data: jsonEncode(data),
        provider: provider,
        qualifiedProvider: '$androidPackage.widget.$provider',
      );
    } catch (_) {
      // Widgets are optional; never break the app because of them.
    }
  }
}

List<Course> coursesForWidget(ScheduleData schedule, int week, int day) {
  return schedule.coursesFor(week: week, day: day).toList(growable: false)
    ..sort((a, b) => a.startSection.compareTo(b.startSection));
}
