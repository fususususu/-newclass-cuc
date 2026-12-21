import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../core/storage/settings_store.dart';
import 'captcha_ocr.dart';
import 'idle_classroom.dart';
import 'schedule_api.dart';

typedef ClassroomCaptcha = Future<String?> Function(CaptchaChallenge, String?);

/// 协和空教室尚未适配：原校空教室系统（CAS 票据 + 移动教务）实现已删除，
/// 此处只保留空教室页面依赖的接口面，查询一律抛「尚未适配」，
/// 不发任何网络请求、不弹验证码。适配时在此实现 loadOptions/query；
/// idle_classroom.dart 的解析模型可复用。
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
    throw const ScheduleException('空教室查询尚未适配协和学院');
  }

  Future<({List<IdleClassroom> rooms, bool dateConfirmed})> query(
    DateTime date,
    String node,
  ) async {
    throw const ScheduleException('空教室查询尚未适配协和学院');
  }
}
