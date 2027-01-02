import 'dart:async';

import 'sync.dart';

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:newclass/data/schedule_api.dart';
import 'package:newclass/data/cookie_session.dart';
import 'package:newclass/core/schedule/web_rows.dart';
import 'package:newclass/core/models/schedule_data.dart';
const syncEndpoint=String.fromEnvironment('CUC_SYNC_ENDPOINT');

/// Listen only on this computer. No shared proxy or server-side account store.
Future<void> serve(Map<String, String> assets) async {
  final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final host = '127.0.0.1:${http.port}';
  final origin = 'http://$host';
  final sessions = <String, ({ScheduleApi api, String uid, DateTime until})>{};
  var last = DateTime.now();
  var active = false;
  WindowsSync? desktop;
  final random = Random.secure();
  final tick = Timer.periodic(const Duration(seconds: 20), (timer) {
    final now = DateTime.now();
    sessions.removeWhere((_, s) {
      if (now.isBefore(s.until)) return false;
      s.api.close();
      return true;
    });
    if (now.difference(last).inMinutes >= 30) {
      desktop?.close();
      timer.cancel();
      http.close(force: true);
    }
  });
  Future<void> handle(HttpRequest request) async {
    final res = request.response;
    res.headers
      ..set('Cache-Control', 'no-store')
      ..set('X-Content-Type-Options', 'nosniff')
      ..set('Referrer-Policy', 'no-referrer')
      ..set(
        'Content-Security-Policy',
        "default-src 'self'; img-src 'self' data:; frame-ancestors 'none'; form-action 'none'; base-uri 'none'; worker-src 'none'; connect-src 'self' $syncEndpoint",
      );
    void json(int status, Object obj) {
      res.statusCode = status;
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode(obj));
    }

    ScheduleApi? current;
    var owns = false;
    try {
      if (request.headers.value('host') != host) {
        res.statusCode = 403;
        return;
      }
      final path = request.uri.path;
      if (request.method == 'GET') {
        final file = path == '/' ? 'index.html' : path.substring(1);
        final asset = assets[file];
        if (asset == null) {
          res.statusCode = 404;
          return;
        }
        last = DateTime.now();
        res.headers.contentType = ContentType.parse(
          {
                'html': 'text/html; charset=utf-8',
                'js': 'text/javascript; charset=utf-8',
                'mjs': 'text/javascript; charset=utf-8',
                'css': 'text/css; charset=utf-8',
                'png': 'image/png',
                'webmanifest': 'application/manifest+json',
              }[file.split('.').last] ??
              'application/octet-stream',
        );
        res.add(base64Decode(asset));
        return;
      }
      if (request.method != 'POST' ||
          request.headers.value('origin') != origin ||
          request.headers.contentType?.mimeType != 'application/json' ||
          request.contentLength < 0 ||
          request.contentLength > 4096 ||
          ![
            '/captcha',
            '/login',
            '/enable',
            '/pause',
            '/sync',
            '/qr',
            '/confirm',
            '/cancel',
          ].contains(path)) {
        res.statusCode = 403;
        return;
      }
      if (active) {
        json(429, {'error': '已有请求进行中，请稍后再试'});
        return;
      }
      active = true;
      owns = true;
      last = DateTime.now();
      final input = jsonDecode(
        await utf8.decoder
            .bind(request)
            .join()
            .timeout(const Duration(seconds: 4)),
      ) as Map;
      if (path == '/captcha') {
        for (final item in sessions.values) {
          item.api.close();
        }
        sessions.clear();
        final api = ScheduleApi(
          session: CookieSession(
            checkUri: (uri) {
              if (!ScheduleApi.bases.contains(uri.origin) ||
                  uri.userInfo.isNotEmpty) {
                throw const FormatException();
              }
            },
          ),
        );
        current = api;
        final c = await api.fetchCaptcha();
        final id = base64Url.encode(
          List.generate(24, (_) => random.nextInt(256)),
        );
        sessions[id] = (
          api: api,
          uid: c.uid,
          until: DateTime.now().add(const Duration(minutes: 3)),
        );
        current = null;
        json(200, {'id': id, 'image': base64Encode(c.imageBytes)});
        return;
      }
      if (path != '/login') {
        final pc = desktop;
        if (pc == null || input['session'] != pc.session) {
          json(401, {'error': '请在这台电脑重新登录教务'});
          return;
        }
        try {
          json(200, await pc.handle(path, input));
        } on FormatException catch (e) {
          pc.message = e.message;
          json(400, {'error': e.message});
        } catch (e) {
          stderr.writeln('sync ${e.runtimeType}');
          pc.message = '同步未完成，请检查网络或重新登录';
          json(502, {'error': '同步未完成，请检查网络或登录状态'});
        }
        return;
      }
      final item = sessions.remove(input['id']);
      current = item?.api;
      if (item == null || DateTime.now().isAfter(item.until)) {
        json(400, {'error': '验证码已失效，请刷新'});
        return;
      }
      final account = (input['account'] as String).trim();
      final password = input['password'] as String;
      final code = (input['code'] as String).trim();
      if (!RegExp(r'^\d{5,20}$').hasMatch(account) ||
          password.isEmpty ||
          code.isEmpty) {
        json(400, {'error': '请检查学号、密码和验证码'});
        return;
      }
      await item.api.login(
        username: account,
        password: password,
        captchaUid: item.uid,
        answer: code,
      );
      final data = await item.api.fetchSchedule();
      final pc = WindowsSync(item.api, account, webRows(data, null));
      desktop?.close();
      desktop = pc;
      current = null;
      try {
        if(syncEndpoint.isEmpty) await pc.load();
        if (pc.enabled) {
          await pc.publish();
          pc.next = DateTime.now().add(const Duration(minutes: 15));
        }
      } catch (_) {
        pc.message = '自动同步未完成，请检查安全存储或网络';
      }
      json(200, {'term':data.semester,'start':SemesterCalendar.defaultStart(data.semester).toIso8601String().substring(0,10),'rows': pc.rows, 'session': pc.session, ...pc.status()});
    } on PasswordRejectedException {
      json(401, {'error': '学号或密码错误，请重新输入'});
    } on CaptchaRejectedException {
      json(400, {'error': '验证码错误，请刷新重试'});
    } catch (_) {
      json(502, {'error': '教务访问或课表解析失败，请检查校园网并刷新验证码'});
    } finally {
      if (owns) active = false;
      current?.close();
      await res.close();
    }
  }

  http.listen(
    (r) => unawaited(handle(r).catchError((Object _) {})),
    onDone: tick.cancel,
  );
  stdout.writeln(origin);
  if (!Platform.executableArguments.contains('--no-launch') &&
      !Platform.environment.containsKey('CUC_NO_OPEN')) {
    await Process.start('rundll32.exe', [
      'url.dll,FileProtocolHandler',
      origin,
    ], mode: ProcessStartMode.detached);
  }
}
