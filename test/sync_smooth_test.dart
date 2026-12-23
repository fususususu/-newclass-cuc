import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:newclass/data/cookie_session.dart';
import 'package:newclass/data/schedule_api.dart';

// 同步期间去卡改造的回归：登录页/登录响应/表单编码/保存预计算
// 全部可在 isolate 执行且结果与主线程一致。
void main() {
  ScheduleData term(int courses) => ScheduleData(
    semester: '2026-2027-1',
    timeModeId: 'cuc',
    weekdays: ScheduleData.weekdayNames,
    slots: ScheduleSlot.fallback,
    courses: [
      for (var i = 0; i < courses; i++)
        Course(
          name: '课程$i',
          teacher: '老师',
          room: '河西A1-401',
          day: 1 + i % 5,
          sections: const [1, 2],
          weeks: const [1, 2, 3],
        ),
    ],
    notes: const [],
    fetchedAt: DateTime(2026, 12, 23),
  );

  test('parseLoginPage 抓全部隐藏字段', () {
    final html =
        '<input type="hidden" name="__VIEWSTATE" value="abc123">'
        '<input type="hidden" name="__EVENTVALIDATION" value="xyz">'
        '<input type="text" name="txtUserName" value="">';
    final fields = parseLoginPage(Uint8List.fromList(utf8.encode(html)), 200);
    expect(fields, {'__VIEWSTATE': 'abc123', '__EVENTVALIDATION': 'xyz'});
  });

  test('classifyLoginResponse 分类成功/验证码/密码/未知', () {
    Uint8List bytes(String s) => Uint8List.fromList(utf8.encode(s));
    expect(
      classifyLoginResponse(bytes('安全退出'), 200, '/xs_main.aspx').outcome,
      'ok',
    );
    final captcha = classifyLoginResponse(
      bytes('验证码错误<input type="hidden" name="__VIEWSTATE" value="v">'),
      200,
      '/default2.aspx',
    );
    expect(captcha.outcome, 'captcha');
    expect(captcha.hiddenFields['__VIEWSTATE'], 'v');
    expect(
      classifyLoginResponse(bytes('密码错误'), 200, '/default2.aspx').outcome,
      'password',
    );
    expect(
      classifyLoginResponse(bytes('请稍候'), 200, '/default2.aspx').outcome,
      'unknown',
    );
  });

  test('gbkFormBytes 中文按 GBK 百分号编码', () {
    final encoded = ascii.decode(
      gbkFormBytes({'RadioButtonList1': '学生', 'txtUserName': 'a b'}),
    );
    // 学生 GBK: D1 A7 C9 FA
    expect(encoded, contains('RadioButtonList1=%D1%A7%C9%FA'));
    expect(encoded, contains('txtUserName=a+b'));
  });

  test('prepareScheduleSave 编码/旧缓存/截断判定', () {
    final old = term(10);
    final rawMain = jsonEncode({...old.toJson(), 'owner': 'me'});
    final prepared = prepareScheduleSave(
      value: term(2),
      rawMain: rawMain,
      rawBackup: null,
      owner: 'me',
      accountEmpty: false,
    );
    expect(prepared.latest?.courses.length, 10);
    expect(prepared.reviewNeeded, isTrue);
    final decoded = jsonDecode(prepared.encoded) as Map<String, dynamic>;
    expect(decoded['owner'], 'me');
    expect((decoded['courses'] as List).length, 2);
    expect(prepared.candidateJson, jsonEncode(term(2).toJson()));
    expect(prepared.latestJson, jsonEncode(old.toJson()));
  });

  test('prepareScheduleSave 主缓存损坏走备份、owner 不符不用', () {
    final backup = jsonEncode({...term(3).toJson(), 'owner': 'me'});
    final prepared = prepareScheduleSave(
      value: term(3),
      rawMain: '{broken',
      rawBackup: backup,
      owner: 'me',
      accountEmpty: false,
    );
    expect(prepared.latest?.courses.length, 3);
    final other = prepareScheduleSave(
      value: term(3),
      rawMain: null,
      rawBackup: backup,
      owner: 'someone-else',
      accountEmpty: false,
    );
    expect(other.latest, isNull);
  });

  test('登录 POST 网络失败带原始错误诊断，不再笼统报网络失败', () async {
    final api = ScheduleApi(
      session: CookieSession(
        client: MockClient((request) async {
          if (request.method == 'POST') {
            throw const SocketException('Connection reset by peer');
          }
          if (request.url.path.contains('CheckCode')) {
            return http.Response.bytes([1], 200);
          }
          return http.Response(
            '<input type="hidden" name="__VIEWSTATE" value="vs" />',
            200,
          );
        }),
      ),
    );
    final challenge = await api.fetchCaptcha();
    await expectLater(
      api.login(
        username: 'u',
        password: 'p',
        captchaUid: challenge.uid,
        answer: 'aB3d',
      ),
      throwsA(
        isA<ScheduleNetworkException>().having(
          (e) => e.message,
          'message',
          contains('Connection reset by peer'),
        ),
      ),
    );
  });

  test('登录全链路 mock 成功：编码+POST+分类不抛错', () async {
    final api = ScheduleApi(
      session: CookieSession(
        client: MockClient((request) async {
          if (request.method == 'POST') {
            expect(request.body, contains('txtUserName=u'));
            return http.Response.bytes(utf8.encode('安全退出'), 200);
          }
          if (request.url.path.contains('CheckCode')) {
            return http.Response.bytes([1], 200);
          }
          return http.Response(
            '<input type="hidden" name="__VIEWSTATE" value="vs" />',
            200,
          );
        }),
      ),
    );
    final challenge = await api.fetchCaptcha();
    await api.login(
      username: 'u',
      password: 'p',
      captchaUid: challenge.uid,
      answer: 'aB3d',
    );
  });

  test('竞速全分支非网络异常时兜底带原始错误详情', () async {
    final api = ScheduleApi(
      session: CookieSession(
        client: MockClient((request) async {
          throw StateError('boom-branch');
        }),
      ),
    );
    await expectLater(
      api.fetchCaptcha(),
      throwsA(
        isA<ScheduleNetworkException>().having(
          (e) => e.message,
          'message',
          allOf(contains('boom-branch'), contains('三台结果')),
        ),
      ),
    );
  });
}
