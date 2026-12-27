import 'dart:io';

import 'package:campus_bridge/campus_bridge.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

import '../core/exams/exam_record.dart';
import '../core/storage/settings_store.dart';

typedef ReminderSpec = ({
  int id,
  String payload,
  DateTime at,
  String title,
  String body,
});
const _examBase = 0x53000000;
const _changeId = _examBase - 1;
bool _ours(int? id) =>
    id != null &&
    (id == _changeId || (id >= _examBase && id < _examBase + 0x01000000));

/// 校方时间固定为北京时间，不受旅行时设备时区变化的影响。
DateTime campusUtc(DateTime wall) => DateTime.utc(
  wall.year,
  wall.month,
  wall.day,
  wall.hour,
  wall.minute,
).subtract(const Duration(hours: 8));

List<ReminderSpec> examReminderPlan(
  Iterable<PersonalExam> items,
  String owner,
  DateTime now,
) {
  final planned = <ReminderSpec>[];
  for (final e in items) {
    final minutes = e.preference.minutes;
    if (minutes == null || !e.active || e.stale) continue;
    final record = e.record;
    final at = campusUtc(record.start!).subtract(Duration(minutes: minutes));
    if (!at.isAfter(now.toUtc())) continue;
    final hash = campusDigest([owner, e.original.id]);
    var id = _examBase + int.parse(hash.substring(0, 6), radix: 16);
    if (planned.any((v) => v.id == id)) {
      id = _examBase + int.parse(hash.substring(6, 12), radix: 16);
    }
    planned.add((
      id: id,
      payload:
          'exam/${campusDigest([hash, record.version, at.toIso8601String()])}',
      at: at,
      title: '${record.kindLabel}提醒',
      body: '${record.course} · ${record.timeLabel} · ${record.roomLabel}',
    ));
  }
  planned.sort((a, b) => a.at.compareTo(b.at));
  return planned;
}

abstract interface class ExamReminders {
  Future<bool> request();
  Future<void> reconcile(
    SettingsStore settings,
    int revision,
    List<PersonalExam> exams, {
    bool switching = false,
  });
}

class DeviceExamReminders implements ExamReminders {
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  bool get _supported => Platform.isAndroid || Platform.isIOS;
  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'cuc_exam_v1',
      '考试提醒',
      channelDescription: '本人设置的考试提醒与安排变动',
      importance: Importance.high,
      priority: Priority.high,
      visibility: NotificationVisibility.private,
    ),
    iOS: DarwinNotificationDetails(),
  );
  Future<void> _init() async {
    if (_initialized) return;
    _initialized =
        await _plugin.initialize(
          settings: const InitializationSettings(
            android: AndroidInitializationSettings('@mipmap/ic_launcher'),
            iOS: DarwinInitializationSettings(
              requestAlertPermission: false,
              requestSoundPermission: false,
              requestBadgePermission: false,
            ),
          ),
        ) ??
        false;
  }

  @override
  Future<bool> request() async {
    if (!_supported) return false;
    await _init();
    if (Platform.isAndroid) {
      return await _plugin
              .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin
              >()
              ?.requestNotificationsPermission() ??
          false;
    }
    return await _plugin
            .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin
            >()
            ?.requestPermissions(alert: true, sound: true, badge: false) ??
        false;
  }

  @override
  Future<void> reconcile(
    SettingsStore settings,
    int revision,
    List<PersonalExam> exams, {
    bool switching = false,
  }) async {
    if (!_supported) return;
    await _init();
    final owner = settings.studentOwner;
    final plan = examReminderPlan(
      exams,
      owner,
      DateTime.now(),
    ).take(60).toList();
    final changes =
        exams
            .where((e) => e.stale && e.preference.minutes != null)
            .map((e) => e.original.version)
            .toList()
          ..sort();
    final prefs = await SharedPreferences.getInstance();
    await withCacheLock(() async {
      if (!await settings.identityCurrent(revision)) return;
      final pending = await _plugin.pendingNotificationRequests();
      final current = {
        for (final item in pending)
          if (_ours(item.id)) item.id: item.payload,
      };
      for (final old in current.entries) {
        if (plan.any((e) => e.id == old.key && e.payload == old.value)) {
          continue;
        }
        await _plugin.cancel(id: old.key);
      }
      if (switching || prefs.getString('exam.notification.owner') != owner) {
        for (final item in await _plugin.getActiveNotifications()) {
          if (_ours(item.id)) await _plugin.cancel(id: item.id!);
        }
        await prefs.setString('exam.notification.owner', owner);
      }
      for (final spec in plan) {
        if (current[spec.id] == spec.payload) continue;
        await _plugin.zonedSchedule(
          id: spec.id,
          scheduledDate: tz.TZDateTime.from(spec.at, tz.UTC),
          title: spec.title,
          body: spec.body,
          payload: spec.payload,
          notificationDetails: _details,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        );
      }
      final key = 'exam.changes.$owner';
      final stamp = campusDigest(changes);
      if (changes.isNotEmpty && prefs.getString(key) != stamp) {
        await _plugin.show(
          id: _changeId,
          title: '考试安排有变动',
          body: '已暂停原提醒，请打开考试中心核对更新。',
          notificationDetails: _details,
        );
        await prefs.setString(key, stamp);
      } else if (!switching && changes.isEmpty && prefs.containsKey(key)) {
        await prefs.remove(key);
      }
    }).timeout(const Duration(seconds: 10));
  }
}
