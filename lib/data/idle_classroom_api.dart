import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../core/storage/settings_store.dart';
import 'captcha_ocr.dart';
import 'idle_classroom.dart';
import 'schedule_api.dart';

typedef ClassroomCaptcha = Future<String?> Function(CaptchaChallenge, String?);

/// 空教室查询已下线（入口已删除）：此处只保留接口面兼容仓库残留，
/// 查询一律抛「已下线」，不发任何网络请求、不弹验证码。
class IdleClassroomApi {
  IdleClassroomApi(
    this.store,
    this.ask, {
    this.client,
    this.clock = DateTime.now,
    this.solve = CaptchaOcr.solve,
  });

  final SettingsStore store;
  final ClassroomCaptcha ask;
  final DateTime Function() clock;
  final Future<String?> Function(Uint8List) solve;
  final http.Client? client;

  void close() => client?.close();

  Future<ClassroomOptions> loadOptions({required bool date}) async {
    throw const ScheduleException('空教室查询已下线');
  }

  Future<({List<IdleClassroom> rooms, bool dateConfirmed})> query(
    DateTime date,
    String node,
  ) async {
    throw const ScheduleException('空教室查询已下线');
  }
}
