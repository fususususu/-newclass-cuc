import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:fast_gbk/fast_gbk.dart';
import 'package:http/http.dart' as http;

import '../core/models/schedule_data.dart';
import '../core/schedule/schedule_parser.dart';
import '../core/schedule/zhengfang_records.dart';
import '../core/schedule/sync_window.dart';
import 'cookie_session.dart';

class ScheduleException implements Exception {
  const ScheduleException(this.message);

  final String message;

  @override
  String toString() => message;
}

class SchedulePausedException extends ScheduleException {
  const SchedulePausedException() : super(ScheduleWindow.message);
}

class ScheduleNetworkException extends ScheduleException {
  const ScheduleNetworkException(super.message);
}

class ScheduleSessionExpiredException extends ScheduleException {
  const ScheduleSessionExpiredException([super.message = '登录状态已失效']);
}

class LoginException extends ScheduleException {
  const LoginException(super.message);
}

class PasswordRejectedException extends LoginException {
  const PasswordRejectedException() : super('账号或密码错误，请在设置中核对后再同步');
}

class ScheduleMaintenanceException extends ScheduleException {
  const ScheduleMaintenanceException() : super('教务系统维护或暂不可用，请稍后再试');
}

class ScheduleBusyException extends ScheduleException {
  const ScheduleBusyException() : super('课表正在同步，请稍后查看');
}

class CaptchaRejectedException extends LoginException {
  const CaptchaRejectedException() : super('验证码错误');
}

class CaptchaChallenge {
  const CaptchaChallenge({required this.uid, required this.imageBytes});

  /// 验证码所属的教务服务器 base（会话与服务器绑定，登录须回同一台）。
  final String uid;
  final Uint8List imageBytes;
}

/// 福建师范大学协和学院老正方教务适配。
///
/// 已确认：内网三台服务器、登录=用户名+密码+4 位图形验证码+身份选学生、
/// 登录后 /xs_main.aspx?xh=<学号>、个人课表
/// /xskbcx.aspx?xh=<学号>&xm=<姓名 GB2312 编码>&gnmkdm=N121603。
///
/// TODO(校园网实测): 登录页路径与表单字段名暂按老正方惯例
/// default2.aspx / CheckCode.aspx / txtUserName / TextBox2 /
/// txtSecretCode / RadioButtonList1 / Button1，__VIEWSTATE 从登录页抓取。
class ScheduleApi {
  ScheduleApi({
    CookieSession? session,
    DateTime Function() clock = DateTime.now,
  }) : session = session ?? CookieSession() {
    // A login or redirect chain can straddle the start of the night window.
    this.session.beforeSend = () {
      if (ScheduleWindow.paused(clock())) throw const SchedulePausedException();
    };
  }

  /// 教务系统1/2/3，按序故障切换。
  static const bases = [
    'http://10.134.240.60',
    'http://10.134.240.68',
    'http://10.134.240.248',
  ];

  // 兼容旧引用（idle_classroom_api 等）；空教室业务待下一阶段适配。
  static const casBase = 'http://10.134.240.60';
  static const jwBase = casBase;
  static const casService = '$jwBase/default2.aspx';

  static const _loginPath = '/default2.aspx'; // 已确认（2026-12-21）
  static const _captchaPath = '/CheckCode.aspx'; // TODO(校园网实测)

  final CookieSession session;

  String _base = bases.first;

  /// 本次同步内已确认不通的服务器，后续步骤直接跳过，不再重复等超时。
  final _deadBases = <String>{};

  /// 上次成功服务器优先，其余按序故障切换；已确认不通的排最后。
  static List<String> orderBases(
    String preferred, [
    Set<String> dead = const {},
  ]) {
    final order = [preferred, ...bases.where((b) => b != preferred)];
    return [
      ...order.where((b) => !dead.contains(b)),
      ...order.where(dead.contains),
    ];
  }

  /// 各阶段硬超时：连接阶段不再串行叠加三台服务器的等待。
  static const captchaTimeout = Duration(seconds: 15);
  static const loginTimeout = Duration(seconds: 15);
  static const scheduleTimeout = Duration(seconds: 20);
  static const recordTimeout = Duration(seconds: 20);

  /// 阶段进度回调（正在竞速哪几台、已连上哪台），供 UI 实时文案。
  void Function(String stage)? onProgress;

  /// 本次同步的候选服务器：上次成功优先，但已确认不通的直接跳过，
  /// 不再排到队尾重复等一轮超时（旧逻辑的卡死点之一）。
  List<String> get _candidates =>
      orderBases(_base).where((b) => !_deadBases.contains(b)).toList();

  static String _hostLabel(String base) => Uri.parse(base).host;

  void _progress(String stage) {
    try {
      onProgress?.call(stage);
    } catch (_) {}
  }

  /// 三台服务器并行竞速：谁先成功用谁，其余分支关闭连接放弃。
  /// 全部失败时按 [pickError] 挑最有信息量的错误抛出。
  /// 网络类失败的服务器记入死名单，本次同步后续阶段不再重试。
  Future<T> _raceBases<T>(
    Future<T> Function(String base, CookieSession session) task, {
    required Duration timeout,
    required String stageLabel,
    required ScheduleException Function(List<Object> errors) pickError,
  }) async {
    final candidates = _candidates;
    if (candidates.isEmpty) {
      throw const ScheduleNetworkException('三台教务服务器均无响应，请确认已连接校园网后重试');
    }
    _progress(
      candidates.length == 1
          ? '$stageLabel（${_hostLabel(candidates.first)}）…'
          : '$stageLabel（三台服务器竞速中）…',
    );
    final sessions = {for (final base in candidates) base: session.clone()};
    final completer = Completer<T>();
    final errors = <Object>[];
    var settled = false;
    var remaining = candidates.length;

    void finish(void Function() complete) {
      if (settled) return;
      settled = true;
      for (final clone in sessions.values) {
        clone.close();
      }
      complete();
    }

    final timer = Timer(timeout, () {
      finish(
        () => completer.completeError(
          ScheduleNetworkException(
            '$stageLabel超时（${timeout.inSeconds} 秒），请确认已连接校园网后重试',
          ),
        ),
      );
    });

    for (final base in candidates) {
      task(base, sessions[base]!).then(
        (value) {
          if (settled) return;
          timer.cancel();
          // 胜出分支的 Cookie 回写主会话，后续登录/拉取沿用同一会话。
          session.mergeFrom(sessions[base]!);
          _progress('已连上 ${_hostLabel(base)}，$stageLabel…');
          finish(() => completer.complete(value));
        },
        onError: (Object error) {
          if (settled) return;
          if (error is SchedulePausedException) {
            timer.cancel();
            finish(() => completer.completeError(error));
            return;
          }
          if (error is ScheduleNetworkException || error is TimeoutException) {
            _deadBases.add(base);
          }
          errors.add(error);
          remaining--;
          if (remaining == 0) {
            timer.cancel();
            finish(() => completer.completeError(pickError(errors)));
          }
        },
      );
    }
    return completer.future;
  }

  /// 全部失败时挑错：会话失效优先（可走登录流程），其次维护，最后网络。
  static ScheduleException _pickRaceError(List<Object> errors) {
    for (final error in errors) {
      if (error is ScheduleSessionExpiredException) return error;
    }
    for (final error in errors) {
      if (error is ScheduleMaintenanceException) return error;
    }
    for (final error in errors) {
      if (error is ScheduleNetworkException) return error;
    }
    for (final error in errors) {
      if (error is ScheduleException) return error;
    }
    return const ScheduleNetworkException('网络连接失败，请确认已连接校园网后重试');
  }

  /// Android 明文流量被拦（跳转到了配置外的 http 地址）时给出明确提示，
  /// 而不是笼统的网络失败让人误以为没连校园网。
  static bool _isCleartextBlocked(Object error) =>
      '$error'.contains('CLEARTEXT') || '$error'.contains('cleartext');

  String _viewState = '';
  String _username = '';
  String _encodedName = '';

  bool get hasCookies => session.exportCookies().isNotEmpty;

  void close() => session.close();

  /// Cookie 与登录身份（服务器/学号/姓名编码）一起持久化，
  /// 静默同步时无需重新登录即可拼课表 URL。兼容旧版纯 Cookie JSON。
  String exportCookiesJson() => jsonEncode({
    'cookies': session.exportCookies(),
    'zhengfang': {'base': _base, 'username': _username, 'xm': _encodedName},
  });

  void importCookiesJson(String raw) {
    if (raw.trim().isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final cookies = decoded['cookies'];
      if (cookies is Map) {
        session.importCookies(Map<String, dynamic>.from(cookies));
        final identity = decoded['zhengfang'];
        if (identity is Map) {
          final base = '${identity['base'] ?? ''}';
          if (bases.contains(base)) _base = base;
          _username = '${identity['username'] ?? ''}';
          _encodedName = '${identity['xm'] ?? ''}';
        }
      } else {
        session.importCookies(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
  }

  static final _maintenance = RegExp(
    r'系统正在维护|系统维护中|正在升级维护|系统升级中|服务暂停|暂停服务|维护期间|系统维护公告|service unavailable|under maintenance|scheduled maintenance',
    caseSensitive: false,
  );

  static final _gbk = GbkCodec(allowMalformed: true);

  /// 老正方页面为 GB2312；若服务器已切 UTF-8 则严格 UTF-8 优先。
  /// 仅用于小页面（登录/身份）；课表与成绩/考试大页走后台 isolate。
  String _decodeBody(http.Response response) =>
      decodeZhengfangBytes(Uint8List.fromList(response.bodyBytes));

  String _checkedBody(http.Response response) {
    final body = _decodeBody(response);
    if (response.statusCode == 408) {
      throw const ScheduleNetworkException('连接超时，请稍后重试');
    }
    if (response.statusCode >= 500 ||
        response.statusCode == 429 ||
        _maintenance.hasMatch(body)) {
      throw const ScheduleMaintenanceException();
    }
    return body;
  }

  /// 打开登录页（抓 __VIEWSTATE 与会话 Cookie），再拉验证码图片。
  /// 三台服务器并行竞速，谁先通谁用；连接阶段硬超时 15 秒。
  /// 上次成功的服务器若已挂，不再串行等它超时才轮到下一台。
  Future<CaptchaChallenge> fetchCaptcha() => _raceBases(
    _fetchCaptchaFrom,
    timeout: captchaTimeout,
    stageLabel: '连接教务',
    pickError: _pickRaceError,
  );

  Future<CaptchaChallenge> _fetchCaptchaFrom(
    String base,
    CookieSession branch,
  ) async {
    try {
      final page = await branch.get(Uri.parse('$base$_loginPath'));
      final html = _checkedBody(page);
      if (page.statusCode >= 400) {
        throw const ScheduleException('验证码加载失败');
      }
      final viewState = _hiddenField(html, '__VIEWSTATE');
      final image = await branch.get(
        Uri.parse('$base$_captchaPath').replace(
          queryParameters: {'t': '${DateTime.now().millisecondsSinceEpoch}'},
        ),
        headers: {'Referer': '$base$_loginPath'},
      );
      if (image.statusCode >= 400 || image.bodyBytes.isEmpty) {
        throw const ScheduleException('验证码加载失败');
      }
      _base = base;
      _viewState = viewState;
      return CaptchaChallenge(
        uid: base,
        imageBytes: Uint8List.fromList(image.bodyBytes),
      );
    } on ScheduleException {
      rethrow;
    } on TimeoutException {
      throw const ScheduleNetworkException('连接超时，请稍后重试');
    } catch (error) {
      if (_isCleartextBlocked(error)) {
        throw const ScheduleNetworkException('教务跳转地址被系统拦截，请稍后重试');
      }
      throw const ScheduleNetworkException('网络连接失败，请确认已连接校园网后重试');
    }
  }

  Future<void> login({
    required String username,
    required String password,
    required String captchaUid,
    required String answer,
  }) =>
      _login(
        username: username,
        password: password,
        captchaUid: captchaUid,
        answer: answer,
      ).timeout(
        loginTimeout,
        onTimeout: () =>
            throw const ScheduleNetworkException('登录教务超时，请确认已连接校园网后重试'),
      );

  Future<void> _login({
    required String username,
    required String password,
    required String captchaUid,
    required String answer,
  }) async {
    // 验证码会话绑定单台服务器，登录必须回到同一台，不做中途切换。
    final base = bases.contains(captchaUid) ? captchaUid : _base;
    try {
      if (_viewState.isEmpty) {
        final page = await session.get(Uri.parse('$base$_loginPath'));
        _viewState = _hiddenField(_checkedBody(page), '__VIEWSTATE');
      }
      final response = await session.post(
        Uri.parse('$base$_loginPath'),
        headers: {
          'Referer': '$base$_loginPath',
          'Content-Type': 'application/x-www-form-urlencoded',
        },
        bodyBytes: _gbkForm({
          '__VIEWSTATE': _viewState,
          // TODO(校园网实测): 以下字段名与身份值暂按老正方惯例。
          'txtUserName': username,
          'TextBox2': password,
          'txtSecretCode': answer,
          'RadioButtonList1': '学生',
          'Button1': '',
        }),
      );
      final body = _checkedBody(response);
      final landed = session.lastUri?.path ?? '';
      if (landed.contains('xs_main') || body.contains('xs_main')) {
        _base = base;
        _username = username;
        _captureIdentity(body);
        if (_encodedName.isEmpty) {
          _encodedName = await _loadIdentity(session, base, username);
        }
        return;
      }
      // Never display a server-supplied message or retry an unknown rejection.
      if (RegExp(r'验证码.{0,5}(错误|不正确|失效)').hasMatch(body)) {
        _viewState = _hiddenField(body, '__VIEWSTATE');
        throw const CaptchaRejectedException();
      }
      if (RegExp(r'(用户名|密码|账号).{0,5}(错误|不正确|不存在)').hasMatch(body)) {
        throw const PasswordRejectedException();
      }
      throw const LoginException('登录失败，请稍后重试');
    } on ScheduleException {
      rethrow;
    } on TimeoutException {
      _deadBases.add(base);
      throw const ScheduleNetworkException('连接超时，请稍后重试');
    } catch (error) {
      _deadBases.add(base);
      if (_isCleartextBlocked(error)) {
        throw const ScheduleNetworkException('教务跳转地址被系统拦截，请稍后重试');
      }
      throw const ScheduleNetworkException('网络连接失败，请确认已连接校园网后重试');
    }
  }

  /// 兼容旧接口：老正方无 CAS 票据，空教室业务待下一阶段适配。
  Future<String> requestServiceTicket({
    required String service,
    required String username,
    required String password,
    required String captchaUid,
    required String answer,
  }) async {
    throw const LoginException('该功能尚未适配协和学院教务');
  }

  /// 拉取课表：三台服务器并行竞速（会话只在登录的那台有效，
  /// 其余分支会报会话失效被忽略），硬超时 20 秒。
  Future<ScheduleData> fetchSchedule() => _raceBases(
    _fetchScheduleFrom,
    timeout: scheduleTimeout,
    stageLabel: '拉取课表',
    pickError: _pickRaceError,
  );

  Future<ScheduleData> _fetchScheduleFrom(
    String base,
    CookieSession branch,
  ) async {
    try {
      var encodedName = _encodedName;
      if (_username.isNotEmpty && encodedName.isEmpty) {
        encodedName = await _loadIdentity(branch, base, _username);
      }
      // xm 已是 GB2312 百分号编码，手工拼 URL 避免 Uri 二次编码 %。
      final uri = Uri.parse(
        '$base/xskbcx.aspx?xh=${Uri.encodeQueryComponent(_username)}'
        '${encodedName.isEmpty ? '' : '&xm=$encodedName'}'
        '&gnmkdm=N121603',
      );
      final response = await branch.get(
        uri,
        headers: {'Referer': '$base/xs_main.aspx?xh=$_username'},
      );
      // 课表页体积大（GBK 全文解码 + HTML 解析），放后台 isolate，
      // 避免同步时阻塞 UI 线程造成卡顿；解析本身也设超时防挂死。
      final bytes = Uint8List.fromList(response.bodyBytes);
      final status = response.statusCode;
      final landedOnLogin =
          branch.lastUri?.path.toLowerCase().contains('default') ?? false;
      final data =
          await Isolate.run(
            () => decodeAndParseSchedule(bytes, status, landedOnLogin),
          ).timeout(
            const Duration(seconds: 10),
            onTimeout: () => throw const ScheduleException('课表解析超时，请重试'),
          );
      _base = base;
      if (encodedName.isNotEmpty) _encodedName = encodedName;
      return data;
    } on ScheduleException {
      rethrow;
    } on TimeoutException {
      throw const ScheduleNetworkException('连接超时，请确认已连接校园网后重试');
    } on ScheduleParseException catch (error) {
      throw ScheduleException(error.message);
    } catch (error) {
      if (_isCleartextBlocked(error)) {
        throw const ScheduleNetworkException('教务跳转地址被系统拦截，请稍后重试');
      }
      throw const ScheduleNetworkException('网络连接失败，请确认已连接校园网后重试');
    }
  }

  /// 成绩查询（老正方 xscjcx.aspx）。gnmkdm 按老正方常见值，
  /// TODO(校园网实测): 协和实际功能码与页面结构待校园网确认。
  Future<List<GradeRecord>> fetchGrades() async {
    final bytes = await _fetchRecordPage('/xscjcx.aspx', 'N121605');
    return Isolate.run(
      () => ZhengfangRecords.parseGrades(decodeZhengfangBytes(bytes)),
    ).timeout(
      const Duration(seconds: 10),
      onTimeout: () => throw const ScheduleException('成绩解析超时，请重试'),
    );
  }

  /// 考试查询（老正方 xskscx.aspx）。gnmkdm 同上，待校园网实测。
  Future<List<ExamRecord>> fetchExams() async {
    final bytes = await _fetchRecordPage('/xskscx.aspx', 'N121604');
    return Isolate.run(
      () => ZhengfangRecords.parseExams(decodeZhengfangBytes(bytes)),
    ).timeout(
      const Duration(seconds: 10),
      onTimeout: () => throw const ScheduleException('考试解析超时，请重试'),
    );
  }

  /// 复用课表登录会话抓成绩/考试页，三台服务器并行竞速，硬超时 20 秒。
  Future<Uint8List> _fetchRecordPage(String path, String gnmkdm) => _raceBases(
    (base, branch) => _fetchRecordPageFrom(branch, base, path, gnmkdm),
    timeout: recordTimeout,
    stageLabel: '连接教务',
    pickError: _pickRaceError,
  );

  Future<Uint8List> _fetchRecordPageFrom(
    CookieSession branch,
    String base,
    String path,
    String gnmkdm,
  ) async {
    try {
      var encodedName = _encodedName;
      if (_username.isNotEmpty && encodedName.isEmpty) {
        encodedName = await _loadIdentity(branch, base, _username);
      }
      final uri = Uri.parse(
        '$base$path?xh=${Uri.encodeQueryComponent(_username)}'
        '${encodedName.isEmpty ? '' : '&xm=$encodedName'}'
        '&gnmkdm=$gnmkdm',
      );
      final response = await branch.get(
        uri,
        headers: {'Referer': '$base/xs_main.aspx?xh=$_username'},
      );
      final bytes = Uint8List.fromList(response.bodyBytes);
      final status = response.statusCode;
      final landedOnLogin =
          branch.lastUri?.path.toLowerCase().contains('default') ?? false;
      // 解码与状态校验在后台 isolate 完成，只回传原始字节供解析。
      await Isolate.run(() => checkRecordPage(bytes, status, landedOnLogin))
          .timeout(
            const Duration(seconds: 10),
            onTimeout: () => throw const ScheduleException('教务页面解析超时，请重试'),
          );
      _base = base;
      if (encodedName.isNotEmpty) _encodedName = encodedName;
      return bytes;
    } on ScheduleException {
      rethrow;
    } on TimeoutException {
      throw const ScheduleNetworkException('连接超时，请确认已连接校园网后重试');
    } catch (error) {
      if (_isCleartextBlocked(error)) {
        throw const ScheduleNetworkException('教务跳转地址被系统拦截，请稍后重试');
      }
      throw const ScheduleNetworkException('网络连接失败，请确认已连接校园网后重试');
    }
  }

  /// 从主框架页面抓课表链接里的 xm（已是 GB2312 编码，原样复用）。
  /// 失败不阻断课表请求，xm 缺失时由服务器按会话判断。
  Future<String> _loadIdentity(
    CookieSession branch,
    String base,
    String username,
  ) async {
    try {
      final response = await branch.get(
        Uri.parse('$base/xs_main.aspx')
            .replace(queryParameters: {'xh': username}),
      );
      return _captureIdentity(_checkedBody(response));
    } catch (_) {
      return '';
    }
  }

  String _captureIdentity(String html) {
    final match = RegExp(r'''xskbcx\.aspx\?[^"'<>]*?xm=([^&"'<>]+)''')
        .firstMatch(html);
    if (match != null) _encodedName = match.group(1)!;
    return _encodedName;
  }

  static String _hiddenField(String html, String name) {
    final match = RegExp('name="$name"[^>]*value="([^"]*)"').firstMatch(html);
    return match?.group(1) ?? '';
  }

  /// 表单按 GB2312 字节百分号编码（身份值“学生”等中文须如此提交）。
  static List<int> _gbkForm(Map<String, String> fields) {
    final parts = <String>[];
    fields.forEach((key, value) {
      parts.add(
        '${_percentEncode(_gbk.encode(key))}='
        '${_percentEncode(_gbk.encode(value))}',
      );
    });
    return ascii.encode(parts.join('&'));
  }

  static String _percentEncode(List<int> bytes) {
    final buffer = StringBuffer();
    for (final byte in bytes) {
      final unreserved =
          (byte >= 0x41 && byte <= 0x5A) || // A-Z
          (byte >= 0x61 && byte <= 0x7A) || // a-z
          (byte >= 0x30 && byte <= 0x39) || // 0-9
          byte == 0x2D || // -
          byte == 0x5F || // _
          byte == 0x2E || // .
          byte == 0x7E; // ~
      if (unreserved) {
        buffer.writeCharCode(byte);
      } else if (byte == 0x20) {
        buffer.write('+');
      } else {
        buffer.write(
          '%${byte.toRadixString(16).toUpperCase().padLeft(2, '0')}',
        );
      }
    }
    return buffer.toString();
  }
}

final _gbkCodec = GbkCodec(allowMalformed: true);
final _maintenancePattern = RegExp(
  r'系统正在维护|系统维护中|正在升级维护|系统升级中|服务暂停|暂停服务|维护期间|系统维护公告|service unavailable|under maintenance|scheduled maintenance',
  caseSensitive: false,
);

/// 老正方字节解码：严格 UTF-8 优先，失败回退 GBK。可在后台 isolate 调用。
String decodeZhengfangBytes(Uint8List bytes) {
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return _gbkCodec.decode(bytes);
  }
}

String _checkedZhengfangBody(Uint8List bytes, int statusCode) {
  final body = decodeZhengfangBytes(bytes);
  if (statusCode == 408) {
    throw const ScheduleNetworkException('连接超时，请稍后重试');
  }
  if (statusCode >= 500 ||
      statusCode == 429 ||
      _maintenancePattern.hasMatch(body)) {
    throw const ScheduleMaintenanceException();
  }
  return body;
}

/// 课表页解码+校验+解析（后台 isolate 执行，逻辑与原主线程版一致）。
ScheduleData decodeAndParseSchedule(
  Uint8List bytes,
  int statusCode,
  bool landedOnLogin,
) {
  final html = _checkedZhengfangBody(bytes, statusCode);
  if (statusCode == 401 || statusCode == 403) {
    throw const ScheduleSessionExpiredException();
  }
  if (statusCode >= 400) {
    throw const ScheduleException('课表请求失败');
  }
  if (!html.contains('星期一') || !RegExp(r'周[一二三四五六日天]第\d+').hasMatch(html)) {
    if (html.contains('维护')) throw const ScheduleMaintenanceException();
    if (RegExp(
          r'请重新登录|登录状态|用户登录|default2?\.aspx',
          caseSensitive: false,
        ).hasMatch(html) ||
        landedOnLogin) {
      throw const ScheduleSessionExpiredException();
    }
    throw const ScheduleException('课表页面异常，请稍后重试');
  }
  return ScheduleParser.parse(html);
}

/// 成绩/考试页解码+状态校验（后台 isolate 执行）。
void checkRecordPage(Uint8List bytes, int statusCode, bool landedOnLogin) {
  final html = _checkedZhengfangBody(bytes, statusCode);
  if (statusCode == 401 || statusCode == 403) {
    throw const ScheduleSessionExpiredException();
  }
  if (statusCode >= 400) {
    throw const ScheduleException('教务页面请求失败，请稍后重试');
  }
  if (html.contains('请重新登录') || landedOnLogin) {
    throw const ScheduleSessionExpiredException();
  }
}
