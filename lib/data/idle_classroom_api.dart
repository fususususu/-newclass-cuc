import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../core/schedule/sync_window.dart';
import '../core/storage/settings_store.dart';
import 'captcha_ocr.dart';
import 'cookie_session.dart';
import 'idle_classroom.dart';
import 'schedule_api.dart';

typedef ClassroomCaptcha = Future<String?> Function(CaptchaChallenge, String?);

/// A single page and identity own this session. No timetable cookies, CAS
/// tickets, mobile tokens or responses are written to disk.
class IdleClassroomApi {
  IdleClassroomApi(
    this.store,
    this.ask, {
    http.Client? client,
    this.clock = DateTime.now,
    this.solve = CaptchaOcr.solve,
  }) : _revision = store.revision,
       _account = store.account {
    _cas = ScheduleApi(
      clock: clock,
      session: CookieSession(client: client, checkUri: _checkUri),
    );
  }

  // TODO(待适配): 原校空教室系统，协和空教室尚未适配（登录票据已禁用）。
  static const _origin = 'https://jwgls.nustti.edu.cn';
  static const _base = '$_origin/njlgdxtzkjxyhd';
  // CAS checks the original string, including the explicit default port.
  static const _service = '$_origin:443/njlgdxtzkjxyhd/loginSso';
  final SettingsStore store;
  final ClassroomCaptcha ask;
  final DateTime Function() clock;
  final Future<String?> Function(Uint8List) solve;
  final int _revision;
  final String _account;
  late final ScheduleApi _cas;
  String? _token;
  bool _closed = false;
  ClassroomOptions _options = const ClassroomOptions();

  void close() {
    _closed = true;
    _token = null;
    _cas.session.clearCookies();
    _cas.close();
  }

  void _check() {
    if (_closed || store.revision != _revision || store.account != _account) {
      throw const ScheduleException('账号已变更，请重新查询');
    }
    if (ScheduleWindow.paused(clock())) throw const SchedulePausedException();
    if (_account.trim().isEmpty || store.password.isEmpty) {
      throw const LoginException('请先在设置中填写教务账号和密码');
    }
  }

  void _checkUri(Uri uri) {
    _check();
    if (uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        (uri.origin != _origin && uri.origin != ScheduleApi.casBase)) {
      throw const ScheduleException('教务服务跳转异常');
    }
  }

  Future<void> _login() async {
    _cas.session.clearCookies();
    String? notice;
    for (var attempt = 0; attempt < 4; attempt++) {
      final challenge = await _cas.fetchCaptcha();
      _check();
      var answer = attempt == 0 ? await solve(challenge.imageBytes) : null;
      _check();
      answer ??= await ask(challenge, notice);
      _check();
      if (answer == null) throw const LoginException('已取消查询');
      try {
        final ticket = await _cas.requestServiceTicket(
          service: _service,
          username: _account,
          password: store.password,
          captchaUid: challenge.uid,
          answer: answer,
        );
        final response = await _cas.session.get(
          Uri.parse(_service).replace(queryParameters: {'ticket': ticket}),
        );
        _check();
        if (response.statusCode != 200 ||
            _cas.session.lastUri?.origin != _origin) {
          throw const LoginException('移动教务登录失败');
        }
        final body = utf8.decode(response.bodyBytes, allowMalformed: true);
        final token = RegExp(r'\btoken=([A-Za-z0-9_.-]+)').firstMatch(body)?[1];
        if (token == null) throw const LoginException('未取得移动教务登录状态');
        _token = token;
        return;
      } on CaptchaRejectedException {
        notice = '验证码错误，请重试';
      }
    }
    throw const CaptchaRejectedException();
  }

  Future<T> _run<T>(Future<T> Function() operation) async {
    _check();
    try {
      if (_token == null) await _login();
      final value = await operation();
      _check();
      return value;
    } on ScheduleSessionExpiredException {
      _token = null;
      _cas.session.clearCookies();
      throw const ScheduleSessionExpiredException('移动教务登录已过期，请重试');
    } on ScheduleException {
      rethrow;
    } on TimeoutException {
      throw const ScheduleNetworkException('连接超时，请稍后重试');
    } catch (_) {
      throw const ScheduleNetworkException('移动教务连接失败，请稍后重试');
    }
  }

  Future<({List data, DateTime? date})> _post(
    String path, [
    Map<String, String>? params,
  ]) async {
    _check();
    final response = await _cas.session.post(
      Uri.parse('$_base/$path').replace(queryParameters: params),
      followRedirects: false,
      headers: {
        'token': _token!,
        'Origin': _origin,
        'Referer': '$_origin/njlgdxtzkjxysjd/',
        'Accept': 'application/json, text/plain, */*',
      },
    );
    _check();
    if (response.statusCode == 401 ||
        response.statusCode == 403 ||
        response.statusCode >= 300 && response.statusCode < 400) {
      throw const ScheduleSessionExpiredException();
    }
    if (response.statusCode != 200) {
      throw const ScheduleException('移动教务请求失败，请稍后重试');
    }
    dynamic json;
    try {
      json = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw const ScheduleException('移动教务返回格式异常');
    }
    if (json is! Map) throw const ScheduleException('移动教务返回格式异常');
    if ('${json['code']}' != '1') {
      if (RegExp(
        r'未授权|未登录|过期|失效|token',
        caseSensitive: false,
      ).hasMatch('${json['Msg']}')) {
        throw const ScheduleSessionExpiredException();
      }
      throw const ScheduleException('教务系统未能完成查询，请检查日期和节次');
    }
    if (json['data'] is! List) throw const ScheduleException('移动教务返回格式异常');
    return (
      data: json['data'] as List,
      date: classroomResponseDate(json['date']),
    );
  }

  // Load separately: an unavailable academic calendar should not disable nodes.
  Future<ClassroomOptions> loadOptions({required bool date}) => _run(() async {
    final values = (await _post(date ? 'getGgjxzlDate' : 'nodeLIst')).data;
    return _options = ClassroomOptions(
      nodes: date
          ? _options.nodes
          : ClassroomOptions.parse(values, const []).nodes,
      lastDate: date
          ? ClassroomOptions.parse(const [], values).lastDate
          : _options.lastDate,
    );
  });

  Future<({List<IdleClassroom> rooms, bool dateConfirmed})> query(
    DateTime date,
    String node,
  ) async {
    _check();
    _options.validate(classroomToday(clock()), date, node);
    return _run(() async {
      final data = await _post('student/getIdleClassroom', {
        'nodeId': node,
        'date': classroomDate(date),
      });
      if (data.date != null && data.date != date) {
        throw const ScheduleException('教务返回日期与请求不符，请重新查询');
      }
      return (
        rooms: IdleClassroom.parse(
          data.data,
          store.schedule?.slots ?? const [],
        ),
        dateConfirmed: data.date != null,
      );
    });
  }
}
