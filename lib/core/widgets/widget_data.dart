import 'dart:async';
import 'dart:convert';
import 'dart:isolate' show Isolate;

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

  // 发布合并+去重：启动/resume/同步保存常在几百毫秒内连发多次
  // 内容相同或相近的发布，每次都跨通道写数据+刷新桌面组件。
  // 首发立即执行（await 语义不变），300ms 窗口内的后续发布只
  // 保留最新一份尾随发出；内容与上次已发布完全一致直接跳过。
  String? _lastPublished;
  String? _pendingData;
  List<Completer<void>> _pendingWaiters = [];
  Timer? _coalesceTimer;
  DateTime? _lastPublishAt;

  Future<void> publishSchedule({
    required ScheduleData? schedule,
    required DateTime? semesterStart,
    DateTime? now,
  }) async {
    if (!enabled) return;
    // 整表展开+编码进 isolate：同步保存尾段在主线程跑一遍
    // 会和界面重建抢同一帧。
    final at = now ?? DateTime.now();
    String encode() => jsonEncode(
      ScheduleWidgetData.build(
        schedule: schedule,
        semesterStart: semesterStart,
        now: at,
      ),
    );
    // 课程少时主线程编码比 isolate 启动还快；多课程才转移。
    final data = (schedule?.courses.length ?? 0) > 60
        ? await Isolate.run(encode)
        : encode();
    if (data == _lastPublished && _pendingData == null) {
      return;
    }
    final last = _lastPublishAt;
    final elapsed = last == null ? null : DateTime.now().difference(last);
    if (_pendingData == null &&
        (elapsed == null || elapsed >= const Duration(milliseconds: 300))) {
      _lastPublished = data;
      _lastPublishAt = DateTime.now();
      return _publishEncoded(data);
    }
    _pendingData = data;
    final waiter = Completer<void>();
    _pendingWaiters.add(waiter);
    _coalesceTimer ??= Timer(
      const Duration(milliseconds: 300) - (elapsed ?? Duration.zero),
      _flushPending,
    );
    return waiter.future;
  }

  void _flushPending() {
    _coalesceTimer = null;
    final data = _pendingData;
    final waiters = _pendingWaiters;
    _pendingData = null;
    _pendingWaiters = [];
    if (data == null || data == _lastPublished) {
      for (final waiter in waiters) {
        waiter.complete();
      }
      return;
    }
    _lastPublished = data;
    _lastPublishAt = DateTime.now();
    unawaited(
      _publishEncoded(data).whenComplete(() {
        for (final waiter in waiters) {
          waiter.complete();
        }
      }),
    );
  }

  Future<void> _publishEncoded(String data) async {
    try {
      await publishWidgetData(
        key: scheduleKey,
        data: data,
        provider: scheduleProvider,
        qualifiedProvider: '$androidPackage.widget.$scheduleProvider',
      );
    } catch (_) {
      // Widgets are optional; never break the app because of them.
      // 发布失败清掉去重记录，下次同内容仍可重试。
      if (_lastPublished == data) _lastPublished = null;
    }
  }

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
}

List<Course> coursesForWidget(ScheduleData schedule, int week, int day) {
  return schedule.coursesFor(week: week, day: day).toList(growable: false)
    ..sort((a, b) => a.startSection.compareTo(b.startSection));
}
