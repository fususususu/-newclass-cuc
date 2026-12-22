import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:newclass/core/schedule/sync_deadline.dart';
import 'package:newclass/data/captcha_ocr.dart';
import 'package:newclass/data/cookie_session.dart';
import 'package:newclass/data/schedule_api.dart';

http.Response _loginPage() => http.Response(
  '<input name="__VIEWSTATE" value="vs" />',
  200,
  headers: {'content-type': 'text/html'},
);

ScheduleApi _api(MockClientHandler handler) =>
    ScheduleApi(session: CookieSession(client: MockClient(handler)));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('连接竞速：上次成功服务器挂死也不串行等待，谁先通谁用', () async {
    final api = _api((request) async {
      if (request.url.host == '10.134.240.60') {
        // 模拟已挂服务器：连接永不返回。
        await Completer<void>().future;
      }
      if (request.url.path.contains('CheckCode')) {
        return http.Response.bytes([1, 2, 3], 200);
      }
      return _loginPage();
    });
    final challenge = await api.fetchCaptcha().timeout(
      const Duration(seconds: 5),
    );
    expect(challenge.uid, isNot('http://10.134.240.60'));
    expect(challenge.imageBytes, [1, 2, 3]);
  });

  test('已确认不通的服务器本次同步不再重试', () async {
    final hits = <String, int>{};
    final api = _api((request) async {
      hits.update(request.url.host, (n) => n + 1, ifAbsent: () => 1);
      if (request.url.host == '10.134.240.60') {
        throw const SocketException('unreachable');
      }
      if (request.url.path.contains('CheckCode')) {
        return http.Response.bytes([9], 200);
      }
      return _loginPage();
    });
    await api.fetchCaptcha();
    final deadHits = hits['10.134.240.60'];
    await api.fetchCaptcha();
    expect(hits['10.134.240.60'], deadHits);
  });

  test('三台全不通时快速明确报错，不叠加串行超时', () async {
    final api = _api((request) async {
      throw const SocketException('unreachable');
    });
    final stopwatch = Stopwatch()..start();
    await expectLater(
      api.fetchCaptcha(),
      throwsA(isA<ScheduleNetworkException>()),
    );
    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 5)));
    // 第二次直接报三台均无响应，不再逐台重试。
    await expectLater(
      api.fetchCaptcha(),
      throwsA(
        isA<ScheduleNetworkException>().having(
          (e) => e.message,
          'message',
          contains('三台教务服务器均无响应'),
        ),
      ),
    );
  });

  test('同步总闸：超时与取消都能脱身，迟到错误被吞', () async {
    final never = Completer<int>();
    await expectLater(
      guardSync(
        never.future,
        deadline: DateTime.now().add(const Duration(milliseconds: 50)),
        cancelSignal: Completer<void>().future,
      ),
      throwsA(isA<TimeoutException>()),
    );

    final cancel = Completer<void>();
    final guarded = guardSync(
      Completer<int>().future,
      deadline: DateTime.now().add(const Duration(minutes: 1)),
      cancelSignal: cancel.future,
    );
    cancel.complete();
    await expectLater(guarded, throwsA(isA<SyncCancelledException>()));

    final late = Completer<int>();
    final cancel2 = Completer<void>();
    final guarded2 = guardSync(
      late.future,
      deadline: DateTime.now().add(const Duration(minutes: 1)),
      cancelSignal: cancel2.future,
    );
    cancel2.complete();
    await expectLater(guarded2, throwsA(isA<SyncCancelledException>()));
    late.completeError(StateError('late'));
    await Future<void>.delayed(Duration.zero);
  });

  test('OCR 平台通道超时按识别失败处理，不挂死', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const channel = MethodChannel('newclass/native');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          await Future<void>.delayed(const Duration(seconds: 5));
          return ['aB3d'];
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    final stopwatch = Stopwatch()..start();
    final answer = await CaptchaOcr.solve(
      Uint8List.fromList([1]),
      timeout: const Duration(milliseconds: 50),
    );
    expect(answer, isNull);
    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 2)));
  });

  test('会话克隆独立、胜出分支 Cookie 可合并回主会话', () {
    final main = CookieSession(
      client: MockClient((_) async => http.Response('', 200)),
    );
    main.importCookies({
      '10.134.240.60': {'a': '1'},
    });
    final branch = main.clone();
    branch.importCookies({
      '10.134.240.68': {'b': '2'},
    });
    expect(main.exportCookies().containsKey('10.134.240.68'), isFalse);
    main.mergeFrom(branch);
    expect(main.exportCookies()['10.134.240.68'], {'b': '2'});
    expect(main.exportCookies()['10.134.240.60'], {'a': '1'});
  });

  test('静默失败后验证码阶段重试被判死的服务器，不被死名单毒化', () async {
    final hits = <String, int>{};
    var failAll = true;
    final api = _api((request) async {
      hits.update(request.url.host, (n) => n + 1, ifAbsent: () => 1);
      if (failAll) throw const SocketException('slow');
      if (request.url.path.contains('CheckCode')) {
        return http.Response.bytes([7], 200);
      }
      return _loginPage();
    });
    await expectLater(
      api.fetchCaptcha(),
      throwsA(isA<ScheduleNetworkException>()),
    );
    failAll = false;
    final challenge = await api.fetchCaptcha(retryDead: true);
    expect(challenge.imageBytes, [7]);
    expect(hits.values.every((n) => n >= 2), isTrue);
  });

  test('登录提交全部隐藏字段（含 EVENTVALIDATION）', () async {
    String? postedBody;
    final api = _api((request) async {
      if (request.method == 'POST') {
        postedBody = String.fromCharCodes(request.bodyBytes);
        return http.Response(
          '<a href="xs_main.aspx?xh=1">主页</a>安全退出',
          200,
          headers: {'content-type': 'text/html; charset=utf-8'},
        );
      }
      if (request.url.path.contains('CheckCode')) {
        return http.Response.bytes([1], 200);
      }
      return http.Response(
        '<input type="hidden" name="__VIEWSTATE" value="vs1" />'
        '<input type="hidden" name="__EVENTVALIDATION" value="ev1" />'
        '<input type="hidden" name="__VIEWSTATEGENERATOR" value="vg1" />',
        200,
        headers: {'content-type': 'text/html'},
      );
    });
    final challenge = await api.fetchCaptcha();
    await api.login(
      username: 'u',
      password: 'p',
      captchaUid: challenge.uid,
      answer: 'aB3d',
    );
    expect(postedBody, contains('__VIEWSTATE=vs1'));
    expect(postedBody, contains('__EVENTVALIDATION=ev1'));
    expect(postedBody, contains('__VIEWSTATEGENERATOR=vg1'));
    expect(postedBody, contains('txtSecretCode=aB3d'));
  });

  test('课表页无星期一字样也能解析，解析失败带页面诊断', () {
    final html =
        '<table id="Table1"><tr><td>周一</td></tr>'
        '<tr><td>高等数学<br>周一第1,2节{第1-16周}<br>张老师<br>河西A1-401</td></tr></table>';
    final data = decodeAndParseSchedule(
      Uint8List.fromList(utf8.encode(html)),
      200,
      false,
    );
    expect(data.courses, isNotEmpty);
    expect(
      () => decodeAndParseSchedule(
        Uint8List.fromList(utf8.encode('<html>空页面</html>')),
        200,
        false,
      ),
      throwsA(
        isA<ScheduleException>().having(
          (e) => e.message,
          'message',
          contains('课表解析失败'),
        ),
      ),
    );
  });

  test('竞速全失败报错带三台各自结果（拒绝/HTTP码）', () async {
    final api = _api((request) async {
      if (request.url.host == '10.134.240.60') {
        throw const SocketException('Connection refused');
      }
      return http.Response('err', 503);
    });
    await expectLater(
      api.fetchCaptcha(),
      throwsA(
        isA<ScheduleException>().having(
          (e) => e.message,
          'message',
          allOf(contains('10.134.240.60'), contains('连接被拒绝')),
        ),
      ),
    );
  });

  test('close 立即结束在途竞速，不等阶段超时', () async {
    final api = _api((request) async {
      await Completer<void>().future;
      return _loginPage();
    });
    final future = api.fetchCaptcha();
    final watch = Stopwatch()..start();
    api.close();
    await expectLater(future, throwsA(isA<ScheduleNetworkException>()));
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
  });

  test('连接自检并行测三台并汇总结果', () async {
    final api = _api((request) async {
      if (request.url.host == '10.134.240.68') {
        throw const SocketException('Connection refused');
      }
      return _loginPage();
    });
    final result = await api.probeServers();
    expect(result, contains('连接自检'));
    expect(result, contains('10.134.240.60 HTTP 200'));
    expect(result, contains('10.134.240.68 连接被拒绝'));
    expect(result, contains('10.134.240.248 HTTP 200'));
  });
}
