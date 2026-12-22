import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/data/captcha_ocr.dart';
import 'package:newclass/data/cookie_session.dart';
import 'package:newclass/data/schedule_api.dart';

void main() {
  test('上次成功服务器优先，已确认不通的排最后', () {
    expect(ScheduleApi.orderBases('http://10.134.240.68'), [
      'http://10.134.240.68',
      'http://10.134.240.60',
      'http://10.134.240.248',
    ]);
    expect(
      ScheduleApi.orderBases('http://10.134.240.68', {'http://10.134.240.68'}),
      [
        'http://10.134.240.60',
        'http://10.134.240.248',
        'http://10.134.240.68',
      ],
    );
  });

  test('单请求超时为内网量级，不再 25 秒叠加', () {
    // 校园网教务服务器慢：12 秒单请求、18 秒含重定向总时限，
    // 阶段上限覆盖串行子请求，避免慢服务器被误判超时。
    expect(CookieSession().timeout, const Duration(seconds: 12));
    expect(CookieSession().requestDeadline, const Duration(seconds: 18));
    expect(ScheduleApi.captchaTimeout, const Duration(seconds: 20));
    expect(ScheduleApi.loginTimeout, const Duration(seconds: 25));
    expect(ScheduleApi.scheduleTimeout, const Duration(seconds: 30));
    expect(
      ScheduleApi.silentScheduleTimeout,
      lessThan(ScheduleApi.scheduleTimeout),
    );
  });

  test('协和 4 位字母数字验证码可被 OCR 提取', () {
    expect(CaptchaOcr.solveCode('aB3d'), 'aB3d');
    expect(CaptchaOcr.solveCode(' a B 3 d '), 'aB3d');
    expect(CaptchaOcr.solveCode('请输入验证码'), isNull);
    expect(CaptchaOcr.solveCode('abc'), isNull);
  });
}
