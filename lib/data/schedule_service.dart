import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/models/schedule_data.dart';
import '../core/storage/settings_store.dart';
import '../core/schedule/sync_window.dart';
import '../core/widgets/widget_data.dart';
import 'captcha_ocr.dart';
import 'foreground_network.dart';
import 'schedule_api.dart';

/// Exists only while callers are waiting on the same daily operation.
class _DailyRun {
  late final Future<bool> result;
  ScheduleException? error;
  ScheduleReviewRequired? review;
  String? cookies;
}

class ScheduleService {
  ScheduleService({
    required this.store,
    required this.widgets,
    ScheduleApi Function()? apiFactory,
    this.clock = DateTime.now,
  }) : _apiFactory = apiFactory ?? (() => ScheduleApi(clock: clock));

  final DateTime Function() clock;

  final SettingsStore store;
  final WidgetPublisher widgets;
  final ScheduleApi Function() _apiFactory;

  ScheduleApi? _api;
  RefreshLease? _lease;
  bool _gateHeld = false;
  int _beginGen = 0;

  /// 是否持有同步会话（租约）；begin 超时后调用方据此强制收尾。
  bool get isBegun => _lease != null;

  /// 同步阶段进度（连接竞速/已连上哪台/拉取中），转发给 UI 实时文案。
  /// setter 同时转发给手动与后台每日同步的 api：后台同步先启动时
  /// 其 api 捕获的是旧回调，手动同步加入等待期间阶段文案会冻结，
  /// 超时提示只剩通用文案、无阶段信息。
  void Function(String stage)? _onProgress;
  ScheduleApi? _dailyApi;

  void Function(String stage)? get onProgress => _onProgress;

  set onProgress(void Function(String stage)? callback) {
    _onProgress = callback;
    _api?.onProgress = callback;
    _dailyApi?.onProgress = callback;
  }

  static const maxCaptchaAttempts = 3;
  final _daily = <int, _DailyRun>{};
  Future<ScheduleData?>? _silent;

  Future<void> begin() async {
    if (ScheduleWindow.paused(clock())) throw const SchedulePausedException();
    final revision = store.revision;
    // 手动同步强制接管：上一轮僵尸会话先清理，后台每日同步
    // 立即取消，租约 force 抢占。busy 错误不得作为最终失败
    // 甩给用户（截图：已用 26 秒后「课表正在同步，请稍后查看」）。
    if (_lease != null) await end();
    _dailyApi?.close();
    final gen = ++_beginGen;
    // 单次 claim、锁等待可抢占（store 内 2 秒跳过锁）：此前
    // 3 次 × 5 秒超时重试且每次排队的 claim 后续还会执行写
    // 僵尸租约，叠加等后台 20 秒正好耗 35 秒才报无法开始。
    final RefreshLease? lease;
    try {
      // claim 内部预算：等锁总 2 秒+reload 1 秒+写租约 2 秒，
      // 外层必须大于内部总和，否则锁内写入没开始就被判超时
      // （v1.0.41 截图：等后台 4 秒+claim 4 秒=已用 8 秒失败）。
      lease = await store
          .claimRefresh(expectedRevision: revision, force: true)
          .timeout(const Duration(seconds: 6));
    } on TimeoutException {
      throw const ScheduleException('无法开始同步：本地锁等待超时（后台任务未释放）');
    }
    if (lease == null) {
      throw ScheduleException(
        revision != store.revision ? '教务账号已更改' : '无法开始同步：租约写入失败，请重试',
      );
    }
    if (gen != _beginGen) {
      // 本次 begin 已被总超时放弃：立即释放刚拿到的租约，不留僵尸会话
      // 堵住后续同步（此前表现为再点同步静默失败/一直忙）。
      await store.releaseRefresh(lease);
      throw const ScheduleException('同步会话已结束');
    }
    _lease = lease;
    // 课表同步优先级最高：后台预下载等任务让路。
    ForegroundNetwork.begin();
    _gateHeld = true;
    try {
      String? raw;
      try {
        raw = await store.readScheduleCookies().timeout(
          const Duration(seconds: 3),
        );
      } on TimeoutException {
        raw = null; // 读不到旧会话就走登录流程，不阻塞同步。
      }
      if (revision != store.revision) throw const ScheduleException('教务账号已更改');
      final api = _api = _apiFactory();
      api.onProgress = onProgress;
      if (raw != null && raw.isNotEmpty) api.importCookiesJson(raw);
    } catch (_) {
      await end();
      rethrow;
    }
  }

  Future<ScheduleData?> trySilentSync() => _silent ??= _tryCookies();

  /// 静默拉取失败原因（转登录后若仍失败，诊断里一并呈现）。
  String? lastSilentError;

  Future<ScheduleData?> _tryCookies() async {
    final api = _requireApi();
    if (!api.hasCookies) return null;
    final lease = _lease!;
    try {
      final data = await api.fetchSchedule(silent: true);
      await _save(data, api, lease);
      return data;
    } on ScheduleReviewRequired {
      rethrow; // 课表已收到、待用户确认，不能当失败转登录。
    } on ScheduleException catch (error) {
      // 会话过期、服务器慢、页面异常都先转验证码登录再试，
      // 不能静默阶段一超时就整轮同步失败、课表收不到。
      lastSilentError = error.message;
      return null;
    }
  }

  // A tap during a daily fetch should share its result, including a rejection
  // or suspicious timetable. Only a skipped check needs a new manual fetch.
  Future<bool> joinDailySync(
    Future<bool> Function(ScheduleReviewRequired) ask,
  ) async {
    final revision = store.revision;
    final run = _daily[revision];
    if (run == null) return false;
    // 手动同步开始阶段必须秒级进入连接：等后台最多 4 秒，
    // 未结束立即关闭其 api 接管，不再等它收尾（此前等
    // 15+5 秒，叠加 claim 超时耗 35 秒才失败）。
    bool saved;
    try {
      saved = await run.result.timeout(const Duration(seconds: 2));
    } on TimeoutException {
      _dailyApi?.close();
      unawaited(run.result.catchError((_) => false));
      return false;
    }
    if (revision != store.revision) throw const ScheduleException('教务账号已更改');
    // 后台每日同步失败不堵手动同步：返回 false 让手动流程新鲜重试，
    // 而不是把后台的超时错误直接甩给用户、课表收不到。
    if (run.error != null) return false;
    final review = run.review;
    if (review == null) return saved;
    if (!await ask(review)) throw const ScheduleException('已保留原课表');
    await store.saveSchedule(
      review.incoming,
      expectedRevision: revision,
      confirmation: review,
      cookies: run.cookies,
      publisher: widgets,
    );
    if (identical(_verifiedLogin, review.incoming) &&
        identical(store.originalSchedule, review.incoming)) {
      _verifiedLogin = null;
      await store.confirmCloudLogin(revision);
    }
    return true;
  }

  /// Refreshes the timetable at most once every 24 hours without any UI.
  /// iOS only reuses saved cookies. Android can also log in through OCR.
  Future<bool> maybeDailySilentSync({DateTime? now}) {
    final current = now ?? clock();
    if (!store.isConfigured || ScheduleWindow.paused(current)) {
      return Future.value(false);
    }
    final revision = store.revision;
    final pending = _daily[revision];
    if (pending != null) return pending.result;
    final run = _daily[revision] = _DailyRun();
    return run.result = _dailySync(current, revision, run).whenComplete(() {
      _daily.remove(revision);
    });
  }

  Future<bool> _dailySync(DateTime current, int revision, _DailyRun run) async {
    ScheduleApi? api;
    RefreshLease? lease;
    var gateHeld = false;
    try {
      lease = await store
          .claimRefresh(expectedRevision: revision, dailyAt: current)
          .timeout(const Duration(seconds: 10), onTimeout: () => null);
      if (lease == null || store.passwordRejected) return false;
      // 每日同步同样占前台网络闸门：通知更新/附件预下载在它
      // 期间让路，不与教务请求抢带宽（此前只有手动同步占闸）。
      ForegroundNetwork.begin();
      gateHeld = true;
      final cookiesOnly = defaultTargetPlatform == TargetPlatform.iOS;
      String? raw;
      try {
        raw = await store.readScheduleCookies().timeout(
          const Duration(seconds: 5),
        );
      } on TimeoutException {
        raw = null;
      }
      if (revision != store.revision) return false;
      if (cookiesOnly && (raw == null || raw.trim().isEmpty)) return false;
      api = _apiFactory();
      _dailyApi = api;
      api.onProgress = onProgress;
      if (raw != null && raw.isNotEmpty) {
        api.importCookiesJson(raw);
      }
      final hasCookies = api.hasCookies;
      if (cookiesOnly && !hasCookies) return false;

      if (!await store
          .markScheduleAutoSyncAttempt(current, lease: lease)
          .timeout(const Duration(seconds: 5), onTimeout: () => false)) {
        return false;
      }
      ScheduleData? data;
      if (hasCookies) {
        try {
          data = await api.fetchSchedule(silent: true);
        } on ScheduleReviewRequired {
          rethrow;
        } on ScheduleException {
          data = null; // 静默失败转 OCR 登录，不直接放弃。
        }
      }
      if (data == null && !cookiesOnly && revision == store.revision) {
        data = await _silentLoginAndFetch(api, lease);
      }
      if (data == null) throw const ScheduleSessionExpiredException();
      await _save(data, api, lease);
      return true;
    } on SchedulePausedException {
      await store.releasePausedAttempt(current, revision);
      return false;
    } on ScheduleReviewRequired catch (review) {
      run.review = review;
      run.cookies = api?.exportCookiesJson();
      return false;
    } catch (error) {
      if (error is ScheduleException &&
          error is! ScheduleSessionExpiredException) {
        run.error = error;
      }
      if (lease != null) {
        if (error is PasswordRejectedException) {
          await store.markPasswordRejected(lease);
        }
        await store.reportRefreshError(lease, widgets);
      }
      return false;
    } finally {
      if (gateHeld) ForegroundNetwork.end();
      if (identical(_dailyApi, api)) _dailyApi = null;
      api?.close();
      if (lease != null) await store.releaseRefresh(lease);
    }
  }

  Future<ScheduleData?> _silentLoginAndFetch(
    ScheduleApi api,
    RefreshLease lease,
  ) async {
    if (!CaptchaOcr.isSupported) return null;
    // 静默登录总限时：验证码竞速 25s + OCR 10s + 登录 25s + 拉取 30s
    // 单轮最坏已不短，三轮叠加必须有总闸，不能后台无限拖。
    final stopwatch = Stopwatch()..start();
    for (var attempt = 0; attempt < maxCaptchaAttempts; attempt++) {
      if (stopwatch.elapsed > const Duration(seconds: 60)) {
        throw const ScheduleNetworkException('连接教务超时，请确认已连接校园网后重试');
      }
      await _checkSession(lease);
      final challenge = await api.fetchCaptcha(retryDead: true);
      final answer = await CaptchaOcr.solve(challenge.imageBytes);
      if (answer == null) continue;
      try {
        return await _login(api, lease, challenge, answer);
      } on CaptchaRejectedException {
        continue;
      } on ScheduleNetworkException {
        // 登录瞬时网络失败换新验证码重试，最后一轮抛错。
        if (attempt == maxCaptchaAttempts - 1) rethrow;
        continue;
      }
    }
    throw const CaptchaRejectedException();
  }

  Future<void> _checkSession(RefreshLease lease) async {
    if (!await store.ownsRefresh(lease) || store.revision != lease.revision) {
      throw const ScheduleException('账号或同步请求已更改');
    }
  }

  /// 同步失败时连接自检三台服务器（独立 api，不依赖同步会话）。
  Future<String> probeServers() async {
    final api = _api ?? _apiFactory();
    try {
      return await api.probeServers().timeout(
        const Duration(seconds: 8),
        onTimeout: () => '连接自检：超时',
      );
    } catch (_) {
      return '连接自检：失败';
    } finally {
      if (!identical(api, _api)) api.close();
    }
  }

  Future<CaptchaChallenge> fetchCaptcha() async {
    final api = _requireApi();
    await _checkSession(_lease!);
    // 静默阶段失败过：被判死的服务器可能只是慢，验证码阶段重试三台。
    return api.fetchCaptcha(retryDead: lastSilentError != null);
  }

  ScheduleData? _verifiedLogin;

  Future<ScheduleData> _login(
    ScheduleApi api,
    RefreshLease lease,
    CaptchaChallenge challenge,
    String answer,
  ) async {
    await _checkSession(lease);
    if (store.account.isEmpty || store.password.isEmpty) {
      throw const LoginException('请先填写教务账号和密码');
    }
    await api.login(
      username: store.account,
      password: store.password,
      captchaUid: challenge.uid,
      answer: answer,
    );
    await _checkSession(lease);
    final result=await api.fetchSchedule();
    _verifiedLogin = result;
    return result;
  }

  Future<ScheduleData> loginAndSync({
    required CaptchaChallenge challenge,
    required String answer,
  }) async {
    final api = _requireApi();
    final lease = _lease!;
    try {
      final data = await _login(api, lease, challenge, answer);
      await _save(data, api, lease);
      return data;
    } on PasswordRejectedException {
      await store.markPasswordRejected(lease);
      rethrow;
    }
  }

  Future<void> confirm(ScheduleReviewRequired review) =>
      _save(review.incoming, _requireApi(), _lease!, confirmation: review);

  Future<void> reportFailure() async {
    final lease = _lease;
    if (lease != null) await store.reportRefreshError(lease, widgets);
  }

  Future<void> end() async {
    _beginGen++; // 让仍在途的 begin 完成后自清理
    if (_gateHeld) {
      _gateHeld = false;
      ForegroundNetwork.end();
    }
    final lease = _lease;
    _lease = null;
    _silent = null;
    _api?.close();
    _api = null;
    if (lease != null) await store.releaseRefresh(lease);
  }

  ScheduleApi _requireApi() {
    final api = _api;
    if (api == null) {
      throw const ScheduleException('同步会话已结束');
    }
    return api;
  }

  Future<void> _save(
    ScheduleData data,
    ScheduleApi api,
    RefreshLease lease, {
    ScheduleReviewRequired? confirmation,
  }) async {
    // 保存含安全存储写与小组件发布，设上限防同步尾段挂死；
    // 超时后底层写入可能仍完成，课表数据本身不会因此损坏。
    try {
      await store
          .saveSchedule(
            data,
            expectedRevision: lease.revision,
            lease: lease,
            confirmation: confirmation,
            cookies: api.exportCookiesJson(),
            publisher: widgets,
          )
          .timeout(const Duration(seconds: 15));
    } on TimeoutException {
      // 超时后校验主缓存：已写入本次课表就算同步成功，
      // 不再让用户对着已更新的课表收到「保存超时」。
      if (!store.hasSavedSchedule(data)) {
        throw const ScheduleException('保存课表超时，请重新打开课表确认');
      }
      return;
    }
    if (!identical(store.originalSchedule, data)) {
      throw const ScheduleException('已有更新课表，已保留当前课表');
    }
    if (identical(_verifiedLogin, data) || api.sessionMatches(store.account)) {
      _verifiedLogin = null;
      await store.confirmCloudLogin(lease.revision);
    }
  }
}
