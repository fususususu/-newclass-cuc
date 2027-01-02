import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:fast_gbk/fast_gbk.dart';

import 'schedule_cli_version.dart' if (dart.library.ui) '../core/app_version.dart';
import '../core/models/schedule_data.dart';
import '../core/schedule/schedule_parser.dart';
import '../core/schedule/semester_form.dart';
import '../core/schedule/zhengfang_records.dart';
import '../core/schedule/sync_window.dart';
import 'cookie_session.dart';

/// 同步诊断版本标记：失败截图尾部带版本号，区分用户装的是哪一版，
/// 避免拿旧版截图查新版代码（2026-12-24 教训）。
const kSyncDiagBuild = AppVersion.diagTag;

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

  // 兼容旧引用（idle_classroom_api 等桩文件）。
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
  // 校园网教务服务器响应慢：验证码=登录页+图片两次请求，登录=提交+跳转
  // (+身份页)，课表=身份页+大页+解析，阶段上限须覆盖串行子请求，
  // 否则服务器只是慢就被误判超时。竞速并行，阶段内不叠加三台等待。
  static const captchaTimeout = Duration(seconds: 20);
  static const loginTimeout = Duration(seconds: 25);
  static const scheduleTimeout = Duration(seconds: 30);

  /// 静默（已保存会话）拉取上限较短：会话多半已过期，快速失败转登录，
  /// 不把总闸耗在注定失败的静默尝试上。
  static const silentScheduleTimeout = Duration(seconds: 15);
  static const recordTimeout = Duration(seconds: 30);

  /// 阶段进度回调（正在竞速哪几台、已连上哪台），供 UI 实时文案。
  void Function(String stage)? onProgress;

  /// 在途竞速的取消器：close() 时立即结束竞速等待，
  /// 否则手动同步抢占后台同步时要等满阶段超时、阶段文案冻结。
  final _raceCancellers = <void Function()>{};

  /// 三台结果摘要：每台连接拒绝/超时/HTTP 码/无响应，诊断截图可定位。
  static String _outcomeSummary(
    List<String> candidates,
    Map<String, String> outcomes,
  ) => candidates
      .map((b) => '${_hostLabel(b)} ${outcomes[b] ?? '无响应'}')
      .join('、');

  static String _classifyOutcome(Object error) {
    final text = '$error';
    if (error is TimeoutException || text.contains('连接超时')) return '连接超时';
    if (text.contains('Connection refused') ||
        text.contains('连接被拒绝') ||
        text.contains('refused')) {
      return '连接被拒绝';
    }
    final http = RegExp(r'HTTP (\d{3})').firstMatch(text);
    if (http != null) return 'HTTP ${http.group(1)}';
    if (error is ScheduleSessionExpiredException) return '登录状态已失效';
    if (error is ScheduleMaintenanceException) return '系统维护';
    if (error is ScheduleException) return error.message;
    return '网络连接失败（${_errorDetail(error)}）';
  }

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
    final outcomes = <String, String>{};
    var settled = false;
    var remaining = candidates.length;
    late final void Function() canceller;

    void finish(void Function() complete) {
      if (settled) return;
      settled = true;
      _raceCancellers.remove(canceller);
      for (final clone in sessions.values) {
        clone.close();
      }
      complete();
    }

    canceller = () {
      finish(
        () => completer.completeError(
          const ScheduleNetworkException('同步已被手动同步接管'),
        ),
      );
    };
    _raceCancellers.add(canceller);

    final timer = Timer(timeout, () {
      finish(
        () => completer.completeError(
          ScheduleNetworkException(
            '$stageLabel超时（已等 ${timeout.inSeconds} 秒；三台结果：'
            '${_outcomeSummary(candidates, outcomes)}），'
            '请确认已连接校园网后重试',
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
          outcomes[base] = _classifyOutcome(error);
          errors.add(_withHost(error, base));
          remaining--;
          if (remaining == 0) {
            timer.cancel();
            final picked = pickError(errors);
            finish(
              () => completer.completeError(
                picked is ScheduleNetworkException
                    ? ScheduleNetworkException(
                        '${picked.message}；三台结果：'
                        '${_outcomeSummary(candidates, outcomes)}',
                      )
                    : picked,
              ),
            );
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
    // 兜底也必须带原始错误：此前裸文案与旧版本无法区分，
    // 截图定位不了是哪条路径抛的。
    return ScheduleNetworkException(
      '网络连接失败（${errors.isEmpty ? '无分支结果' : _errorDetail(errors.first)}），'
      '请确认已连接校园网后重试',
    );
  }

  /// 给竞速分支错误标注服务器，诊断截图能看出哪台出了什么问题。
  static Object _withHost(Object error, String base) {
    final host = _hostLabel(base);
    if (error is ScheduleSessionExpiredException) {
      return ScheduleSessionExpiredException('登录状态已失效（$host）');
    }
    if (error is ScheduleMaintenanceException) return error;
    if (error is ScheduleNetworkException) {
      return ScheduleNetworkException('${error.message}（服务器 $host）');
    }
    if (error is ScheduleException) {
      return ScheduleException('${error.message}（服务器 $host）');
    }
    return error;
  }

  /// Android 明文流量被拦（跳转到了配置外的 http 地址）时给出明确提示，
  /// 而不是笼统的网络失败让人误以为没连校园网。
  static bool _isCleartextBlocked(Object error) =>
      '$error'.contains('CLEARTEXT') || '$error'.contains('cleartext');

  Map<String, String> _hiddenFields = {};
  String _username = '';
  String _encodedName = '';

  bool get hasCookies => session.exportCookies().isNotEmpty;
  bool sessionMatches(String account) =>
      account.isNotEmpty && _username == account && hasCookies;

  void close() {
    for (final cancel in _raceCancellers.toList()) {
      cancel();
    }
    session.close();
  }

  /// 连接自检：并行测三台登录页连通性（每台 6 秒上限），
  /// 同步失败时显示结果，区分校园网不通与单台服务器故障。
  Future<String> probeServers() async {
    final results = await Future.wait(
      bases.map((base) async {
        final branch = session.clone();
        final watch = Stopwatch()..start();
        try {
          final response = await branch
              .get(Uri.parse('$base$_loginPath'), discardBody: true)
              .timeout(const Duration(seconds: 6));
          return '${_hostLabel(base)} HTTP ${response.statusCode}'
              '（${watch.elapsed.inMilliseconds}ms）';
        } catch (error) {
          return '${_hostLabel(base)} ${_classifyOutcome(error)}';
        } finally {
          branch.close();
        }
      }),
    );
    return '连接自检：${results.join('、')}';
  }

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

  /// 打开登录页（抓 __VIEWSTATE 与会话 Cookie），再拉验证码图片。
  /// 三台服务器并行竞速，谁先通谁用；连接阶段硬超时 15 秒。
  /// 上次成功的服务器若已挂，不再串行等它超时才轮到下一台。
  /// [retryDead]：静默拉取失败后转登录时为 true——静默阶段被判死的
  /// 服务器可能只是慢不是真死，验证码阶段重新给三台机会，
  /// 否则死名单会毒化后续阶段、同步直接报三台无响应收不到课表。
  Future<CaptchaChallenge> fetchCaptcha({bool retryDead = false}) async {
    if (retryDead) _deadBases.clear();
    final result = await _raceBases(
      _fetchCaptchaFrom,
      timeout: captchaTimeout,
      stageLabel: '连接教务获取验证码',
      pickError: _pickRaceError,
    );
    // 只有胜出分支的服务器/隐藏字段生效，落败分支不污染共享状态。
    _base = result.challenge.uid;
    _hiddenFields = result.hiddenFields;
    return result.challenge;
  }

  Future<({CaptchaChallenge challenge, Map<String, String> hiddenFields})>
  _fetchCaptchaFrom(String base, CookieSession branch) async {
    try {
      final page = await branch.get(Uri.parse('$base$_loginPath'));
      if (page.statusCode >= 400) {
        throw ScheduleException('验证码加载失败（HTTP ${page.statusCode}）');
      }
      // 三台竞速各下载一份登录页：GBK 解码+隐藏字段正则若在
      // 主线程跑三遍，同步一开始界面就掉帧。字节零拷贝转移
      // 进 isolate，只回传隐藏字段。
      final pageBytes = TransferableTypedData.fromList([page.bodyBytes]);
      final pageStatus = page.statusCode;
      final hiddenFields = await Isolate.run(
        () => parseLoginPage(pageBytes.materialize().asUint8List(), pageStatus),
      );
      final image = await branch.get(
        Uri.parse('$base$_captchaPath').replace(
          queryParameters: {'t': '${DateTime.now().millisecondsSinceEpoch}'},
        ),
        headers: {'Referer': '$base$_loginPath'},
      );
      if (image.statusCode >= 400 || image.bodyBytes.isEmpty) {
        throw ScheduleException('验证码加载失败（HTTP ${image.statusCode}）');
      }
      return (
        challenge: CaptchaChallenge(uid: base, imageBytes: image.bodyBytes),
        hiddenFields: hiddenFields,
      );
    } on ScheduleException {
      rethrow;
    } on TimeoutException {
      throw const ScheduleNetworkException('连接超时，请稍后重试');
    } catch (error) {
      if (_isCleartextBlocked(error)) {
        throw const ScheduleNetworkException('教务跳转地址被系统拦截，请稍后重试');
      }
      throw ScheduleNetworkException(
        '$error'.contains('refused')
            ? '连接被拒绝，请确认已连接校园网后重试'
            : '网络连接失败（${_errorDetail(error)}），请确认已连接校园网后重试',
      );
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
        onTimeout: () => throw ScheduleNetworkException(
          '登录教务超时（已等 ${loginTimeout.inSeconds} 秒，服务器 '
          '${_hostLabel(bases.contains(captchaUid) ? captchaUid : _base)}），'
          '请确认已连接校园网后重试',
        ),
      );

  Future<void> _login({
    required String username,
    required String password,
    required String captchaUid,
    required String answer,
  }) async {
    // 验证码会话绑定单台服务器，登录必须回到同一台，不做中途切换。
    final base = bases.contains(captchaUid) ? captchaUid : _base;
    _progress('登录教务（${_hostLabel(base)}）…');
    try {
      if (_hiddenFields.isEmpty) {
        final page = await session.get(Uri.parse('$base$_loginPath'));
        _hiddenFields = await _parseLoginPageAsync(
          page.bodyBytes,
          page.statusCode,
        );
      }
      final response = await session.post(
        Uri.parse('$base$_loginPath'),
        headers: {
          'Referer': '$base$_loginPath',
          'Content-Type': 'application/x-www-form-urlencoded',
        },
        // __VIEWSTATE 可达数十 KB，GBK 百分号编码逐字节拼
        // 字符串放 isolate，主线程不付这一下。字段先落局部
        // 变量：闭包直接读实例字段会捕获 this（内含不可跨
        // isolate 发送的 HttpClient），AOT 下可能瞬间抛错被
        // 误报成网络连接失败。
        bodyBytes: _encodeLoginForm(username, password, answer),
      );
      // 登录响应可能是整页主框架：解码+正则分类进 isolate，
      // 主线程只收结论（成功/验证码错/密码错/未知+隐藏字段+xm）。
      final landed = session.lastUri?.path ?? '';
      final responseBytes = TransferableTypedData.fromList([
        response.bodyBytes,
      ]);
      final responseStatus = response.statusCode;
      final verdict = await Isolate.run(
        () => classifyLoginResponse(
          responseBytes.materialize().asUint8List(),
          responseStatus,
          landed,
        ),
      );
      if (verdict.outcome == 'ok') {
        _base = base;
        _deadBases.remove(base); // 刚登录成功，这台必然活着。
        _username = username;
        if (verdict.encodedName.isNotEmpty) {
          _encodedName = verdict.encodedName;
        }
        if (_encodedName.isEmpty) {
          _encodedName = await _loadIdentity(session, base, username);
        }
        return;
      }
      // Never display a server-supplied message or retry an unknown rejection.
      if (verdict.outcome == 'captcha') {
        _hiddenFields = verdict.hiddenFields;
        throw const CaptchaRejectedException();
      }
      if (verdict.outcome == 'password') {
        throw const PasswordRejectedException();
      }
      // 服务器只回登录页且无明确原因：带上服务器与状态码供截图定位，
      // 不回显服务器原文。
      throw LoginException(
        '登录失败：服务器 ${_hostLabel(base)} 返回登录页'
        '（HTTP ${response.statusCode}），可能是验证码失效或表单不匹配，请重试',
      );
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
      throw ScheduleNetworkException(
        '$error'.contains('refused')
            ? '连接被拒绝，请确认已连接校园网后重试'
            : '网络连接失败（${_errorDetail(error)}），请确认已连接校园网后重试',
      );
    }
  }

  // 表单编码在主线程同步做：__VIEWSTATE 数十 KB 百分号编码
  // 实测毫秒级，比 isolate 启动还快；且彻底消除 isolate 闭包
  // 捕获 this（内含 HttpClient 不可发送）在 AOT 下瞬间抛错、
  // 被误报网络连接失败的嫌疑（run #38/#39 真机 0 秒失败）。
  List<int> _encodeLoginForm(String username, String password, String answer) {
    return gbkFormBytes({
      ..._hiddenFields,
      // TODO(校园网实测): 以下字段名与身份值暂按老正方惯例。
      'txtUserName': username,
      'TextBox2': password,
      'txtSecretCode': answer,
      'RadioButtonList1': '学生',
      'Button1': '',
    });
  }

  /// 原始错误摘要（截断）：笼统「网络连接失败」无法从截图
  /// 定位是连接重置、TLS 还是本地抛错，诊断必须带原文。
  static String _errorDetail(Object error) {
    final text = '${error.runtimeType}: $error'
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return text.length <= 140 ? text : '${text.substring(0, 140)}…';
  }

  /// 兼容旧接口：老正方无 CAS 票据，空教室查询已下线。
  Future<String> requestServiceTicket({
    required String service,
    required String username,
    required String password,
    required String captchaUid,
    required String answer,
  }) async {
    throw const LoginException('该功能已下线');
  }

  /// 拉取课表：三台服务器并行竞速（会话只在登录的那台有效，
  /// 其余分支会报会话失效被忽略），硬超时 20 秒。
  /// Query only the personal timetable, using the postback controls returned
  /// by the currently authenticated school server. Never change enrollment.
  Future<ScheduleData> fetchSemester(String target) async {
    if (!validSemester(target) || _username.isEmpty || !hasCookies) {
      throw const ScheduleSessionExpiredException();
    }
    final uri=Uri.parse('$_base/xskbcx.aspx?xh=${Uri.encodeQueryComponent(_username)}'
      '${_encodedName.isEmpty?'':'&xm=$_encodedName'}&gnmkdm=N121603');
    final branch=session.clone();
    try{
      var response=await branch.get(uri,headers:{'Referer':'$_base/xs_main.aspx?xh=$_username'},followRedirects:false);
      for(var attempt=0;attempt<=2;attempt++){
        if(response.statusCode>=300&&response.statusCode<400)throw const ScheduleSessionExpiredException();
        if(response.statusCode!=200)throw ScheduleException('学期课表请求失败（HTTP ${response.statusCode}）');
        final form=SemesterForm.parse(_checkedZhengfangBody(response.bodyBytes,response.statusCode));
        if(form.doc.querySelector('input[type=password]')!=null)throw const ScheduleSessionExpiredException();
        if(form.semester==target){
          final data=decodeAndParseSchedule(response.bodyBytes,200,false);
          if(data.semester==target&&data.courses.isNotEmpty)return data;
        }
        if(attempt==2)break;
        final payload=form.change(target);
        response=await branch.post(uri,headers:{'Referer':uri.toString(),'Content-Type':'application/x-www-form-urlencoded'},bodyBytes:gbkFormBytes(payload),followRedirects:false);
      }
      throw const ScheduleException('教务系统没有返回对应学期的课表，已保留本机数据');
    }on FormatException catch(e){throw ScheduleException(e.message);}
    on TimeoutException{throw const ScheduleNetworkException('学期查询超时，请稍后再试');}
    finally{branch.close();}
  }

  Future<ScheduleData> fetchSchedule({bool silent = false}) async {
    final result = await _raceBases(
      _fetchScheduleFrom,
      timeout: silent ? silentScheduleTimeout : scheduleTimeout,
      stageLabel: silent ? '用已保存登录状态拉取课表' : '拉取课表',
      pickError: _pickRaceError,
    );
    _base = result.base;
    if (result.encodedName.isNotEmpty) _encodedName = result.encodedName;
    return result.data;
  }

  Future<({ScheduleData data, String base, String encodedName})>
  _fetchScheduleFrom(String base, CookieSession branch) async {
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
      // 课表大页字节零拷贝转移进 isolate：此前 fromList 拷贝
      // 一遍、Isolate.run 传参再拷贝一遍，主线程两次大内存
      // 拷贝正落在同步期间。
      final bytes = TransferableTypedData.fromList([response.bodyBytes]);
      final status = response.statusCode;
      final landedOnLogin =
          branch.lastUri?.path.toLowerCase().contains('default') ?? false;
      final data =
          await Isolate.run(
            () => decodeAndParseSchedule(
              bytes.materialize().asUint8List(),
              status,
              landedOnLogin,
            ),
          ).timeout(
            const Duration(seconds: 10),
            onTimeout: () => throw const ScheduleException('课表解析超时，请重试'),
          );
      return (data: data, base: base, encodedName: encodedName);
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
      throw ScheduleNetworkException(
        '$error'.contains('refused')
            ? '连接被拒绝，请确认已连接校园网后重试'
            : '网络连接失败（${_errorDetail(error)}），请确认已连接校园网后重试',
      );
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
  Future<Uint8List> _fetchRecordPage(String path, String gnmkdm) async {
    final result = await _raceBases(
      (base, branch) => _fetchRecordPageFrom(branch, base, path, gnmkdm),
      timeout: recordTimeout,
      stageLabel: '连接教务',
      pickError: _pickRaceError,
    );
    _base = result.base;
    if (result.encodedName.isNotEmpty) _encodedName = result.encodedName;
    return result.bytes;
  }

  Future<({Uint8List bytes, String base, String encodedName})>
  _fetchRecordPageFrom(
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
      final bytes = response.bodyBytes;
      final status = response.statusCode;
      final landedOnLogin =
          branch.lastUri?.path.toLowerCase().contains('default') ?? false;
      // 解码与状态校验在后台 isolate 完成，只回传原始字节供解析。
      await Isolate.run(() => checkRecordPage(bytes, status, landedOnLogin))
          .timeout(
            const Duration(seconds: 10),
            onTimeout: () => throw const ScheduleException('教务页面解析超时，请重试'),
          );
      return (bytes: bytes, base: base, encodedName: encodedName);
    } on ScheduleException {
      rethrow;
    } on TimeoutException {
      throw const ScheduleNetworkException('连接超时，请确认已连接校园网后重试');
    } catch (error) {
      if (_isCleartextBlocked(error)) {
        throw const ScheduleNetworkException('教务跳转地址被系统拦截，请稍后重试');
      }
      throw ScheduleNetworkException(
        '$error'.contains('refused')
            ? '连接被拒绝，请确认已连接校园网后重试'
            : '网络连接失败（${_errorDetail(error)}），请确认已连接校园网后重试',
      );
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
      final bytes = TransferableTypedData.fromList([response.bodyBytes]);
      final status = response.statusCode;
      return await Isolate.run(
        () =>
            captureIdentityFromPage(bytes.materialize().asUint8List(), status),
      );
    } catch (_) {
      return '';
    }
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
  // 不再用「星期一+周X第N」硬门槛拦截：表头写法不同（周一/星期一）
  // 时页面明明有课却被判异常。先解析，解析不到再分类失败原因。
  try {
    return ScheduleParser.parse(html);
  } on ScheduleParseException catch (error) {
    if (html.contains('维护')) throw const ScheduleMaintenanceException();
    if (RegExp(
          r'请重新登录|登录状态|用户登录|default2?\.aspx',
          caseSensitive: false,
        ).hasMatch(html) ||
        landedOnLogin) {
      throw const ScheduleSessionExpiredException();
    }
    throw ScheduleException(
      '课表解析失败：${error.message}'
      '（页面 ${(bytes.length / 1024).toStringAsFixed(0)} KB，'
      'HTTP $statusCode），请重试同步',
    );
  }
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

/// 登录页解码+隐藏字段抓取（后台 isolate 执行）。
// 两次 isolate 任务分开创建闭包，避免处理登录响应时再次传递已转移的首页数据。
Future<Map<String, String>> _parseLoginPageAsync(Uint8List bytes, int status) {
  final page = TransferableTypedData.fromList([bytes]);
  return Isolate.run(
    () => parseLoginPage(page.materialize().asUint8List(), status),
  );
}

/// 抓全部隐藏字段（__VIEWSTATE/__EVENTVALIDATION/
/// __VIEWSTATEGENERATOR 等）原样回提交；只回 VIEWSTATE 时
/// 部分正方部署会拒绝登录且只回登录页，表现为静默失败。
Map<String, String> parseLoginPage(Uint8List bytes, int statusCode) {
  final html = _checkedZhengfangBody(bytes, statusCode);
  return _parseHiddenFields(html);
}

Map<String, String> _parseHiddenFields(String html) {
  final fields = <String, String>{};
  for (final tag in RegExp(
    r'<input[^>]*>',
    caseSensitive: false,
  ).allMatches(html)) {
    final text = tag.group(0)!;
    if (!RegExp(r'type\s*=\s*"?hidden', caseSensitive: false).hasMatch(text)) {
      continue;
    }
    final name = RegExp(r'name\s*=\s*"([^"]+)"').firstMatch(text)?.group(1);
    if (name == null || name.isEmpty) continue;
    fields[name] =
        RegExp(r'value\s*=\s*"([^"]*)"').firstMatch(text)?.group(1) ?? '';
  }
  return fields;
}

String _captureIdentity(String html) {
  final match = RegExp(r'''xskbcx\.aspx\?[^"'<>]*?xm=([^&"'<>]+)''')
      .firstMatch(html);
  return match?.group(1) ?? '';
}

/// 主框架页解码+抓 xm（后台 isolate 执行）；失败由调用方吞掉。
String captureIdentityFromPage(Uint8List bytes, int statusCode) =>
    _captureIdentity(_checkedZhengfangBody(bytes, statusCode));

/// 登录响应分类（后台 isolate 执行）：只回结论与小字段，
/// 不把整页 HTML 带回主线程。outcome: ok/captcha/password/unknown。
({String outcome, Map<String, String> hiddenFields, String encodedName})
classifyLoginResponse(Uint8List bytes, int statusCode, String landedPath) {
  final body = _checkedZhengfangBody(bytes, statusCode);
  if (landedPath.contains('xs_main') ||
      body.contains('xs_main') ||
      body.contains('安全退出') ||
      body.contains('退出登录')) {
    return (
      outcome: 'ok',
      hiddenFields: const {},
      encodedName: _captureIdentity(body),
    );
  }
  if (RegExp(r'验证码.{0,5}(错误|不正确|失效)').hasMatch(body)) {
    return (
      outcome: 'captcha',
      hiddenFields: _parseHiddenFields(body),
      encodedName: '',
    );
  }
  if (RegExp(r'(用户名|密码|账号).{0,5}(错误|不正确|不存在)').hasMatch(body)) {
    return (outcome: 'password', hiddenFields: const {}, encodedName: '');
  }
  return (outcome: 'unknown', hiddenFields: const {}, encodedName: '');
}

/// 表单按 GB2312 字节百分号编码（身份值“学生”等中文须如此
/// 提交）；__VIEWSTATE 大，逐字节拼接在后台 isolate 执行。
List<int> gbkFormBytes(Map<String, String> fields) {
  final parts = <String>[];
  fields.forEach((key, value) {
    parts.add(
      '${_percentEncode(_gbkCodec.encode(key))}='
      '${_percentEncode(_gbkCodec.encode(value))}',
    );
  });
  return ascii.encode(parts.join('&'));
}

String _percentEncode(List<int> bytes) {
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
      buffer.write('%${byte.toRadixString(16).toUpperCase().padLeft(2, '0')}');
    }
  }
  return buffer.toString();
}
