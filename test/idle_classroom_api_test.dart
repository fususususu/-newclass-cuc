import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/schedule/sync_window.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/data/cookie_session.dart';
import 'package:newclass/data/idle_classroom.dart';
import 'package:newclass/data/idle_classroom_api.dart';
import 'package:newclass/data/schedule_api.dart';
import 'package:newclass/features/classrooms/classrooms.dart';
import 'package:newclass/theme/app_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

const _service = 'https://jwgls.nustti.edu.cn:443/njlgdxtzkjxyhd/loginSso';
const _groups = [
  {
    'teachingBuildingName': '东楼',
    'teachingBuildingId': 'east',
    'classroomList': [
      {
        'classroomId': 'one',
        'classroomname': 'E201',
        'seatnumber': '120',
        'idletime': '0102小节',
      },
    ],
  },
  {
    'teachingBuildingName': '西楼',
    'teachingBuildingId': 'west',
    'classroomList': [
      {
        'classroomId': 'two',
        'classroomname': 'W301',
        'seatnumber': 60,
        'idletime': '0304小节',
      },
    ],
  },
];

http.Response _json(Object data) =>
    http.Response.bytes(utf8.encode(jsonEncode(data)), 200);
http.Response _success(Object data) => _json({'code': '1', 'data': data});

class _Portal {
  DateTime now = DateTime.utc(2026, 3, 3, 3);
  DateTime get day => classroomToday(now);
  final calls = <http.Request>[];
  int count(String path) =>
      calls.where((r) => r.url.path.endsWith(path)).length;
  FutureOr<http.Response?> Function(http.Request)? override;
  bool automatic = true;

  IdleClassroomApi api(SettingsStore store, ClassroomCaptcha ask) =>
      IdleClassroomApi(
        store,
        ask,
        client: MockClient(reply),
        solve: (_) async => automatic ? '4' : null,
        clock: () => now,
      );

  Future<http.Response> reply(http.Request request) async {
    calls.add(request);
    final changed = await override?.call(request);
    if (changed != null) return changed;
    return switch (request.url.pathSegments.lastOrNull ?? '') {
      'kaptcha' => _json({'uid': 'mock', 'content': 'AA=='}),
      '' => http.Response(
        '',
        200,
        headers: {'date': 'Wed, 04 Mar 2026 03:00:00 GMT'},
      ),
      'tickets' => _json({'ticket': 'ST-test'}),
      'loginSso' => http.Response(
        '',
        302,
        headers: {'location': '/return', 'set-cookie': 'example=mock; Path=/'},
      ),
      'return' => http.Response(
        'location.href="/#/casLogin?token=demo.test-value"',
        200,
      ),
      'nodeLIst' => _success([
        for (final n in ['01', '02', '03', '04']) {'nodeName': n},
      ]),
      'getGgjxzlDate' => _success([
        {'endDate': '2026-03-18'},
      ]),
      'getIdleClassroom' => _success(_groups),
      'sso.jsp' => http.Response('xsMain', 200),
      _ => http.Response('', 404),
    };
  }
}

void main() {
  late SharedPreferences prefs;
  late FakeCredentialStore credentials;
  late SettingsStore store;
  late _Portal portal;
  late IdleClassroomApi api;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    credentials = FakeCredentialStore()..cookies = 'mock-timetable';
    store = SettingsStore(prefs, credentials)
      ..account = 'mock-user-one'
      ..password = 'test-only';
    portal = _Portal();
    api = portal.api(store, (_, _) async => null);
  });
  tearDown(() => api.close());

  test('独立移动会话复用 CAS，正确发起节次和日期查询，不保存登录状态', () async {
    final nodes = await api.loadOptions(date: false);
    expect(nodes.nodes, [1, 2, 3, 4]);
    final calendar = await api.loadOptions(date: true);
    expect(calendar.lastDate, DateTime(2026, 3, 18));
    final rooms = await api.query(DateTime(2026, 3, 5), '0304');
    expect(rooms.rooms.length, 2);
    expect(rooms.dateConfirmed, isFalse);
    expect(portal.calls.map((r) => r.url.pathSegments.lastOrNull ?? ''), [
      'kaptcha',
      '',
      'tickets',
      'loginSso',
      'return',
      'nodeLIst',
      'getGgjxzlDate',
      'getIdleClassroom',
    ]);
    final cas = portal.calls[2];
    expect(cas.bodyFields['service'], _service);
    expect(
      Uri.parse(cas.headers['referer']!).queryParameters['service'],
      _service,
    );
    expect(portal.calls[3].url.queryParameters.containsKey('ticket'), isTrue);
    expect(
      portal.calls.take(5).every((r) => !r.headers.containsKey('token')),
      isTrue,
    );
    final request = portal.calls.last;
    expect(request.method, 'POST');
    expect(request.url.path, '/njlgdxtzkjxyhd/student/getIdleClassroom');
    expect(request.url.queryParameters, {
      'nodeId': '0304',
      'date': '2026-3-05',
    });
    expect(request.headers['token'] == 'demo.test-value', isTrue);
    expect(request.headers['cookie'] == 'example=mock', isTrue);
    expect(request.headers['origin'], 'https://jwgls.nustti.edu.cn');
    expect(
      request.headers['referer'],
      'https://jwgls.nustti.edu.cn/njlgdxtzkjxysjd/',
    );
    expect(request.body, isEmpty);
    expect(credentials.cookies == 'mock-timetable', isTrue);
    expect(prefs.getKeys(), isEmpty);
    for (final p in classroomPeriods.keys) {
      await api.query(portal.day, p);
      expect(portal.calls.last.url.queryParameters['nodeId'], p);
    }
    expect(portal.count('tickets'), 1);
  });

  test('如有回显日期则核对，不展示日期不符的结果', () async {
    await api.loadOptions(date: true);
    portal.override = (_) =>
        _json({'code': 1, 'date': '2026-03-06', 'data': _groups});
    expect((await api.query(DateTime(2026, 3, 6), 'M')).dateConfirmed, isTrue);
    await expectLater(
      api.query(DateTime(2026, 3, 7), 'M'),
      throwsA(isA<ScheduleException>()),
    );
  });

  test('原课表与移动端换票均使用各自 service', () async {
    portal.override = (request) {
      if (request.url.path.endsWith('tickets')) {
        return _json({'tgt': 'TGT-example'});
      }
      if (request.url.path.endsWith('TGT-example')) {
        return http.Response(
          '',
          201,
          headers: {'location': '/?ticket=ST-demo'},
        );
      }
      return null;
    };
    final timetable = ScheduleApi(
      session: CookieSession(client: MockClient(portal.reply)),
      clock: () => portal.now,
    );
    addTearDown(timetable.close);
    await timetable.login(
      username: 'mock',
      password: 'mock',
      captchaUid: 'mock',
      answer: '4',
    );
    await api.query(portal.day, '0102');
    expect(
      portal.calls
          .where((r) => r.method == 'POST' && r.url.host == 'cas.nustti.edu.cn')
          .map((r) => r.bodyFields['service']),
      [ScheduleApi.casService, ScheduleApi.casService, _service, _service],
    );
    expect(portal.count('sso.jsp'), 1);
  });

  test('账号缺失、无效节次、未确认日期和夜间均在发请求前中止', () async {
    store.password = '';
    await expectLater(
      api.query(portal.day, '0102'),
      throwsA(isA<LoginException>()),
    );
    store.password = 'test-only';
    await expectLater(
      api.query(portal.day, '0304'),
      throwsA(isA<ScheduleException>()),
    );
    await expectLater(
      api.query(DateTime(2026, 3, 4), '0102'),
      throwsA(isA<ScheduleException>()),
    );
    portal.now = DateTime.utc(2026, 3, 3, 13);
    await expectLater(
      api.query(portal.day, '0102'),
      throwsA(isA<SchedulePausedException>()),
    );
    portal.now = DateTime.utc(2026, 3, 3, 21, 59);
    await expectLater(
      api.loadOptions(date: true),
      throwsA(isA<SchedulePausedException>()),
    );
    expect(portal.calls, isEmpty);
    portal.now = DateTime.utc(2026, 3, 3, 22);
    await api.query(portal.day, '0102');
    expect(portal.count('getIdleClassroom'), 1);
  });

  test('跳转途中进入 21 点，下一跳被拦截', () async {
    portal.override = (r) {
      if (r.url.path.endsWith('loginSso')) {
        portal.now = DateTime.utc(2026, 3, 3, 13);
      }
      return null;
    };
    await expectLater(
      api.query(portal.day, '0102'),
      throwsA(isA<SchedulePausedException>()),
    );
    expect(portal.count('return'), 0);
  });

  test('拒绝外域 SSO 跳转，查询请求不转发移动登录头', () async {
    for (final path in ['loginSso', 'getIdleClassroom']) {
      portal.override = (r) => r.url.path.endsWith(path)
          ? http.Response(
              '',
              302,
              headers: {'location': 'https://example.invalid/test'},
            )
          : null;
      await expectLater(
        api.query(portal.day, '0102'),
        throwsA(isA<ScheduleException>()),
      );
    }
    expect(portal.count('test'), 0);
  });

  test('切换账号或密码后丢弃迟到结果，禁止复用会话', () async {
    portal.override = (r) async {
      if (r.url.path.endsWith('getIdleClassroom')) {
        await store.updatePassword('mock-new');
      }
      return null;
    };
    await expectLater(
      api.query(portal.day, '0102'),
      throwsA(isA<ScheduleException>()),
    );
    await store.updateAccount('mock-user-two', password: 'test-only');
    await expectLater(
      api.query(portal.day, '0102'),
      throwsA(isA<ScheduleException>()),
    );
    expect(portal.count('getIdleClassroom'), 1);
  });

  test('错误验证码换图并提示手动输入，取消立即停止', () async {
    final notices = <String?>[];
    final manual = portal.api(store, (_, notice) async {
      notices.add(notice);
      return null;
    });
    addTearDown(manual.close);
    portal.override = (r) => r.url.path.endsWith('tickets')
        ? _json({
            'data': {'code': 'CODEFALSE'},
          })
        : null;
    await expectLater(
      manual.query(portal.day, '0102'),
      throwsA(isA<LoginException>()),
    );
    expect(notices, ['验证码错误，请重试']);
    expect(portal.count('kaptcha'), 2);
    expect(portal.count('tickets'), 1);
  });

  test('验证码手动回退，密码错误不重试，不回显服务器消息', () async {
    portal.automatic = false;
    final manual = portal.api(store, (_, _) async => '4');
    addTearDown(manual.close);
    for (final code in ['PASSERROR', 'UNKNOWN']) {
      portal.override = (r) => r.url.path.endsWith('tickets')
          ? _json({
              'data': {'code': code},
              'meta': {'message': 'do-not-echo'},
            })
          : null;
      await expectLater(
        manual.query(portal.day, '0102'),
        throwsA(
          isA<LoginException>().having(
            (e) => e.message.contains('do-not-echo'),
            'sanitized',
            false,
          ),
        ),
      );
    }
    expect(portal.count('tickets'), 2);
    expect(portal.count('getIdleClassroom'), 0);
  });

  test('未授权只清理移动会话，下次点击才重新认证', () async {
    portal.override = (r) => r.url.path.endsWith('getIdleClassroom')
        ? _json({'code': '0', 'Msg': '未授权访问'})
        : null;
    await expectLater(
      api.query(portal.day, '0102'),
      throwsA(isA<ScheduleSessionExpiredException>()),
    );
    expect(portal.count('tickets'), 1);
    portal.override = null;
    await api.query(portal.day, '0102');
    expect(portal.count('tickets'), 2);
    expect(credentials.cookies == 'mock-timetable', isTrue);
  });

  test('服务异常、超时、无效结构与空列表区分处理，错误不含响应体', () async {
    for (final response in [
      http.Response('do-not-echo', 500),
      http.Response('do-not-echo', 200),
      _success({}),
      _json({'code': 0, 'Msg': 'do-not-echo'}),
    ]) {
      portal.override = (r) =>
          r.url.path.endsWith('getIdleClassroom') ? response : null;
      await expectLater(
        api.query(portal.day, '0102'),
        throwsA(
          isA<ScheduleException>().having(
            (e) => e.message.contains('do-not-echo'),
            'sanitized',
            false,
          ),
        ),
      );
    }
    portal.override = (_) => throw TimeoutException('do-not-echo');
    await expectLater(
      api.query(portal.day, '0102'),
      throwsA(isA<ScheduleNetworkException>()),
    );
    portal.override = (_) => _success([]);
    expect((await api.query(portal.day, '0102')).rooms, isEmpty);
  });

  Future<void> mount(
    WidgetTester tester, {
    double width = 390,
    double scale = 1,
  }) async {
    await tester.binding.setSurfaceSize(Size(width, 1050));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: store,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: MediaQuery(
            data: MediaQueryData(
              size: Size(width, 1050),
              textScaler: TextScaler.linear(scale),
            ),
            child: ClassroomsPage(
              clock: () => portal.now,
              apiFactory: portal.api,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String text) async {
    final item = find.text(text).last;
    await t.ensureVisible(item);
    await t.tap(item);
    await t.pumpAndSettle();
  }

  testWidgets('不自动联网，筛选搜索与收藏在本地完成，账号切换隔离并恢复收藏', (t) async {
    await mount(t);
    expect(portal.calls, isEmpty);
    await tap(t, '查询空教室');
    expect(find.text('推荐'), findsOneWidget);
    await t.tap(find.byTooltip('收藏教室').first);
    await t.pumpAndSettle();
    await tap(t, '只看收藏');
    expect(find.text('W301'), findsNothing);
    expect(find.text('E201'), findsOneWidget);
    await tap(t, '重置筛选');
    await t.enterText(find.byType(TextField), 'w30');
    await t.pumpAndSettle();
    expect(find.text('E201'), findsNothing);
    await tap(t, '重置筛选');
    for (final (title, option) in [
      ('教学楼', '东楼'),
      ('楼层', '2 层'),
      ('容量', '≥ 100 座'),
      ('时段', '第 1–2 节'),
    ]) {
      final menu = find.byTooltip(title);
      await t.ensureVisible(menu);
      await t.tap(menu);
      await t.pumpAndSettle();
      await tap(t, option);
      expect(find.text('W301'), findsNothing);
    }
    expect(portal.count('getIdleClassroom'), 1);
    expect(prefs.getKeys().any((key) => key.contains(store.account)), isFalse);
    await store.updateAccount('mock-user-two', password: 'test-only');
    await t.pumpAndSettle();
    expect(find.text('E201'), findsNothing);
    await tap(t, '查询空教室');
    expect(find.byTooltip('取消收藏'), findsNothing);
    await store.updateAccount('mock-user-one', password: 'test-only');
    await t.pumpAndSettle();
    await tap(t, '查询空教室');
    expect(find.byTooltip('取消收藏'), findsOneWidget);
    await t.tap(find.byTooltip('取消收藏'));
    await t.pumpAndSettle();
    expect(find.byTooltip('取消收藏'), findsNothing);
    expect(portal.count('tickets'), 3);
  });

  testWidgets('动态选择日期和节次，变更时段清空旧结果', (t) async {
    await mount(t);
    await tap(t, '自选节次');
    await tap(t, '第 2 节');
    await tap(t, '第 4 节');
    await tap(t, '确定');
    await tap(t, '今天 3月3日');
    await tap(t, '8');
    await tap(t, 'OK');
    await tap(t, '查询空教室');
    expect(portal.calls.last.url.queryParameters, {
      'nodeId': '0104',
      'date': '2026-3-08',
    });
    expect(find.textContaining('已请求 2026-3-08，教务未返回日期'), findsOneWidget);
    expect(find.text('E201'), findsOneWidget);
    await tap(t, '晚上');
    expect(find.text('E201'), findsNothing);
    await tap(t, '查询空教室');
    expect(portal.calls.last.url.queryParameters['nodeId'], 'E');
  });

  testWidgets('按当前课表时段预选，发请求前核验移动教务的节次，并显示估算时长', (t) async {
    store.schedule = ScheduleData(
      semester: '',
      timeModeId: '',
      weekdays: const [],
      slots: const [
        ScheduleSlot(label: '3,4节', sections: [3, 4], timeRange: '10:00-11:35'),
      ],
      courses: const [],
      notes: const [],
      fetchedAt: portal.now,
    );
    await mount(t);
    final chip = find.widgetWithText(ChoiceChip, '第 3–4 节');
    expect(t.widget<ChoiceChip>(chip).selected, isTrue);
    expect(portal.calls, isEmpty);
    await tap(t, '查询空教室');
    expect(portal.count('nodeLIst'), 1);
    expect(portal.calls.last.url.queryParameters['nodeId'], '0304');
    expect(find.textContaining('约 95 分钟'), findsOneWidget);
  });

  testWidgets('节次元数据失败仍可查快捷时段，空结果不误报为加载错误', (t) async {
    portal.override = (r) => switch (r.url.pathSegments.lastOrNull) {
      'nodeLIst' => _success([]),
      'getIdleClassroom' => _success([]),
      _ => null,
    };
    await mount(t);
    await tap(t, '自选节次');
    expect(find.textContaining('教务未提供可选节次'), findsOneWidget);
    await tap(t, '下午');
    await tap(t, '查询空教室');
    expect(portal.calls.last.url.queryParameters['nodeId'], 'A');
    expect(find.textContaining('所选时段没有空教室'), findsOneWidget);
    expect(find.textContaining('教务未返回日期'), findsOneWidget);
    expect(portal.count('getGgjxzlDate'), 0);
  });

  testWidgets('夜间禁用查询，早上自动恢复入口，小屏大字正常展示', (t) async {
    portal.now = DateTime.utc(2026, 3, 3, 21, 59);
    await mount(t, width: 320, scale: 1.4);
    expect(find.text(ScheduleWindow.message), findsOneWidget);
    await tap(t, '查询空教室');
    expect(portal.calls, isEmpty);
    portal.now = DateTime.utc(2026, 3, 3, 22);
    await t.pump(const Duration(minutes: 1));
    await tap(t, '查询空教室');
    expect(portal.count('getIdleClassroom'), 1);
    await t.drag(find.byType(CustomScrollView), const Offset(0, -500));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });
}
