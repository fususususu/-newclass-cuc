import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/app.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/electricity_balance.dart';
import 'package:newclass/core/models/room_ref.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/data/electricity_api.dart';
import 'package:newclass/data/electricity_service.dart';
import 'package:newclass/data/schedule_api.dart';
import 'package:newclass/data/schedule_service.dart';
import 'package:newclass/data/update_service.dart';
import 'package:newclass/features/schedule/captcha_sheet.dart';
import 'package:newclass/features/settings/settings_screen.dart';
import 'package:newclass/features/study/study_screen.dart';
import 'package:newclass/features/update/update_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

const _review = bool.fromEnvironment('UI_REVIEW');
const _longName = '计算机组成原理与系统结构';
const _room = RoomRef(
  roomNo: '2612',
  sysid: 'test',
  areaid: 'a',
  districtid: 'd',
  buildid: 'b',
  floorid: '6',
  roomid: '12',
  roomName: '612室',
  buildName: '二号学生公寓',
  floorName: '6楼',
);

class _Power extends ElectricityApi {
  bool offline = false;
  bool choose = false;
  @override
  Future<RoomRef> findRoom(String roomNo, {String? buildFilter}) async {
    if (choose) {
      throw AmbiguousRoomException('2612', [
        _room,
        RoomRef.fromJson({
          ..._room.toJson(),
          'buildName': '二号学生公寓北楼',
          'buildid': 'n',
        }),
      ]);
    }
    return _room;
  }

  @override
  Future<ElectricityBalance> queryBalance(RoomRef room) async {
    if (offline) throw const ElectricityNetworkException('网络连接失败');
    return ElectricityBalance(
      degree: '76.38',
      fetchedAt: DateTime.now(),
      room: room,
    );
  }
}

ScheduleData _sample(DateTime day, {bool empty = false}) {
  const times = [
    '08:00-09:40',
    '10:00-11:40',
    '14:00-15:40',
    '16:00-17:40',
    '18:30-20:10',
  ];
  const list = [
    ('高等数学', '博学楼 302', '陈老师'),
    ('大学英语', '明理楼 201', '周老师'),
    (_longName, '实验楼 403', '王老师'),
    ('体育', '东操场', '杜老师'),
    ('线性代数', '博学楼 210', '钱老师'),
    ('数字电路', '实验楼 102', '顾老师'),
    ('工程制图', '明理楼 403', '李老师'),
  ];
  Course lesson(int weekday, int slot, int index) {
    final (name, room, teacher) = list[index];
    return Course(
      name: name,
      day: weekday,
      room: room,
      teacher: teacher,
      sections: [slot * 2 + 1, slot * 2 + 2],
      weeks: List.generate(18, (i) => i + 1),
      timeLabel: '第${slot * 2 + 1}-${slot * 2 + 2}节',
      timeRange: times[slot],
      flag: index == 3 ? 'P' : '',
    );
  }

  return ScheduleData(
    semester: '2026-2027-1',
    timeModeId: 'test',
    weekdays: ScheduleData.weekdayNames,
    slots: [
      for (int i = 0; i < times.length; i++)
        ScheduleSlot(
          label: '${i * 2 + 1},${i * 2 + 2}节',
          sections: [i * 2 + 1, i * 2 + 2],
          timeRange: times[i],
        ),
    ],
    courses: empty
        ? []
        : [
            const Course(
              name: '跨节实践课',
              day: 1,
              sections: [1, 2, 3, 4],
              weeks: [13],
              timeRange: '08:00-11:40',
              room: '实验楼 104',
            ),
            const Course(
              name: '讨论课',
              day: 1,
              sections: [1, 2],
              weeks: [13],
              timeRange: '08:00-09:40',
              room: '实验楼 103',
            ),
            for (int d = 1; d <= 7; d++)
              if (d == day.weekday) ...[
                lesson(d, 0, 0),
                lesson(d, 1, 1),
                lesson(d, 2, 2),
                lesson(d, 4, 3),
              ] else ...[
                lesson(d, d % 2, (d + 1) % 7),
                lesson(d, d % 2 + 2, (d + 3) % 7),
                if (d % 3 == 1) lesson(d, 4, 6),
                if (d == 1) lesson(d, 1, 4),
              ],
          ],
    notes: const [],
    fetchedAt: day,
  );
}

void _expectStudyNavigation(WidgetTester tester, Size size) {
  const tabs = {
    'today': '今日课表',
    'week': '课表',
    'study': '学习',
    'campus': '校园',
    'settings': '设置',
  };
  final wide = size.width >= 840;
  final rail = find.byType(NavigationRail);
  final indicator = find.byKey(const ValueKey('main-indicator'));
  if (wide) {
    final navigation = tester.widget<NavigationRail>(rail);
    expect(navigation.destinations, hasLength(tabs.length));
    expect(navigation.selectedIndex, 2);
    expect(indicator, findsNothing);
  } else {
    expect(rail, findsNothing);
    expect(
      tester.getCenter(indicator).dx,
      closeTo(
        tester.getCenter(find.byKey(const ValueKey('main-study'))).dx,
        0.5,
      ),
    );
  }
  var previousEnd = 0.0;
  for (final MapEntry(key: name, value: label) in tabs.entries) {
    final tab = find.byKey(ValueKey('main-$name'));
    final text = find.descendant(
      of: tab,
      matching: find.text(label),
      matchRoot: true,
    );
    expect(text.hitTestable(), findsOneWidget, reason: label);
    expect(
      tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
      isFalse,
      reason: label,
    );
    final rect = tester.getRect(tab);
    expect(
      wide ? rect.top : rect.left,
      greaterThanOrEqualTo(previousEnd),
      reason: label,
    );
    previousEnd = wide ? rect.bottom : rect.right;
  }
}

// Opt-in local captures use installed fonts only. No font binaries or pictures ship in the app.
Future<void> _loadFonts() async {
  final dir = Platform.environment['REVIEW_FONTS']!;
  for (final family in ['Roboto', 'MaterialIcons']) {
    final loader = FontLoader(family);
    for (final path
        in family == 'Roboto'
            ? [
                Platform.environment['REVIEW_CJK']!,
                if (Platform.environment['REVIEW_CJK_BOLD']
                    case final String path)
                  path,
              ]
            : ['$dir/MaterialIcons-Regular.otf']) {
      loader.addFont(File(path).readAsBytes().then(ByteData.sublistView));
    }
    await loader.load();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (_review) setUpAll(_loadFonts);
  for (final size in [
    const Size(390, 844),
    const Size(360, 740),
    const Size(768, 1024),
    const Size(1280, 880),
  ]) {
    for (final brightness in Brightness.values) {
      final id = '${size.width.toInt()}-${brightness.name}';
      testWidgets('campus screens $id', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        tester.binding.platformDispatcher.platformBrightnessTestValue =
            brightness;
        if (size.width == 360) {
          tester.binding.platformDispatcher.textScaleFactorTestValue = 1.25;
        }
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          tester.binding.platformDispatcher.clearPlatformBrightnessTestValue();
          tester.binding.platformDispatcher.clearTextScaleFactorTestValue();
        });
        final frame = GlobalKey();
        Future<void> capturePng(String name) async {
          final boundary =
              frame.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          await tester.runAsync(() async {
            final image = await boundary.toImage(
              pixelRatio: size.width < 500 ? 2 : 1,
            );
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            image.dispose();
            final output =
                Platform.environment['REVIEW_OUTPUT'] ?? 'build/ui-review';
            final file = File('$output/$id/$name.png');
            await file.parent.create(recursive: true);
            await file.writeAsBytes(data!.buffer.asUint8List());
          });
        }

        Future<void> capture(String name) async {
          if (name == 'building') {
            await tester.pump(const Duration(milliseconds: 500));
          } else {
            await tester.pumpAndSettle();
          }
          expect(tester.takeException(), isNull, reason: name);
          if (_review) await capturePng(name);
        }

        Future<void> tap(Finder finder) async {
          await tester.tap(finder);
          await tester.pumpAndSettle();
        }

        Future<void> tapText(String label) => tap(find.text(label));
        Future<void> tapMain(String name) =>
            tap(find.byKey(ValueKey('main-$name')));
        Future<void> tapCampus(String name) async {
          final tab = find.byKey(ValueKey('campus-$name'));
          await tester.ensureVisible(tab);
          await tap(tab);
        }

        const channel = MethodChannel('newclass/native');
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          channel,
          (call) async => call.method == 'appVersion'
              ? {'name': '1.1.1', 'code': 22}
              : null,
        );
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final now = DateTime.now();
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final store = SettingsStore(prefs, FakeCredentialStore());
        await store.load();
        final widgets = WidgetPublisher(enabled: false);
        final power = _Power();
        addTearDown(power.close);
        final pickupRequests = <String>[];
        final client = MockClient((request) async {
          final sn = jsonDecode(request.body)['sn'] as String;
          pickupRequests.add(sn);
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'code': 200,
                'data': {
                  'saved': sn.endsWith('1') ? 1 : 0,
                  'code_pick': '309618',
                  'cabinet': {
                    'name': '二号公寓东侧取餐柜',
                    'scene': '二号公寓东门 · 自行车棚旁',
                    'box': '18',
                  },
                },
              }),
            ),
            200,
          );
        });
        addTearDown(client.close);
        await http.runWithClient(() async {
          await tester.pumpWidget(
            RepaintBoundary(
              key: frame,
              child: NewClassApp(
                store: store,
                electricityService: ElectricityService(
                  api: power,
                  store: store,
                  widgets: widgets,
                ),
                scheduleService: ScheduleService(
                  store: store,
                  widgets: widgets,
                ),
                widgets: widgets,
                enablePlatformServices: false,
              ),
            ),
          );
          await capture('setup');
          final fields = find.byType(TextField);
          await tester.enterText(fields.at(0), '2026000000');
          await tester.enterText(fields.at(1), 'sample');
          await tester.enterText(fields.at(2), '2612');
          await tester.pump();
          tester.view.viewInsets = const FakeViewPadding(bottom: 280);
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('开始使用'));
          await capture('keyboard');
          tester.view.resetViewInsets();
          await tester.pumpAndSettle();
          await tapText('开始使用');
          expect(find.text('同步课表'), findsOneWidget);
          await capture('unsynced');
          await store.saveSchedule(_sample(now));
          await store.setSemesterStart(now.subtract(const Duration(days: 91)));
          await tapMain('week');
          await capture('week');
          await tapText('第 14 周');
          await capture('weeks');
          await tester.tap(
            find.descendant(
              of: find.byType(BottomSheet),
              matching: find.text('13'),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('第 13 周'), findsOneWidget);
          await capture('overlap');
          final practical = tester.getRect(
            find
                .ancestor(
                  of: find.text('跨节实践课'),
                  matching: find.byType(InkWell),
                )
                .first,
          );
          final seminar = tester.getRect(
            find
                .ancestor(of: find.text('讨论课'), matching: find.byType(InkWell))
                .first,
          );
          expect(practical.overlaps(seminar), isFalse);
          expect(practical.height, greaterThan(seminar.height));
          if (size.width < 500) {
            await tester.drag(
              find.byKey(const ValueKey('week-days')),
              const Offset(-160, 0),
            );
            await tester.pumpAndSettle();
            double offset(String key) => tester
                .widget<SingleChildScrollView>(find.byKey(ValueKey(key)))
                .controller!
                .offset;
            expect(offset('week-days'), greaterThan(0));
            expect(offset('week-days'), offset('week-dates'));
          }
          await tap(find.byTooltip('下一周'));
          expect(find.text('第 14 周'), findsOneWidget);
          await tapMain('today');
          expect(find.text(_longName), findsOneWidget);
          await capture('today');
          // Narrow layouts can place the third lesson below the fold.
          final lesson = find.text(_longName);
          await tester.ensureVisible(lesson);
          await tester.pumpAndSettle();
          await tap(lesson);
          expect(
            find.byType(CloseButton),
            findsOneWidget,
            reason: 'course details should open for $_longName',
          );
          await capture('details');
          await tester.tap(find.byType(CloseButton));
          await tester.pumpAndSettle();
          final empty = _sample(
            now.add(const Duration(seconds: 1)),
            empty: true,
          );
          try {
            await store.saveSchedule(empty);
            fail('已有课程时清空课表应先确认');
          } on ScheduleReviewRequired catch (review) {
            await store.saveSchedule(empty, confirmation: review);
          }
          await capture('free');
          expect(find.text('今天没有课程'), findsOneWidget);
          // The store ignores snapshots older than the empty schedule above.
          await store.saveSchedule(
            _sample(now.add(const Duration(seconds: 2))),
          );
          expect(store.schedule!.courses, isNotEmpty);
          await tapMain('study');
          _expectStudyNavigation(tester, size);
          final study = find.byType(StudyScreen);
          expect(
            find.descendant(of: study, matching: find.text('学习')),
            findsOneWidget,
          );
          expect(find.text('作业与待办').hitTestable(), findsOneWidget);
          await capture('study');
          final preferences = find.textContaining('课表偏好');
          await tester.dragUntilVisible(
            preferences,
            study,
            const Offset(0, -200),
          );
          await tester.pumpAndSettle();
          expect(preferences.hitTestable(), findsOneWidget);
          expect(find.textContaining('学期存档'), findsOneWidget);
          await tapMain('campus');
          await capture('campus-overview');
          await tapCampus('identity');
          expect(
            find.byKey(const ValueKey('identity-pinduoduo')),
            findsOneWidget,
          );
          expect(find.byKey(const ValueKey('identity-taobao')), findsOneWidget);
          await capture('campus-identity');

          power.choose = true;
          await tester.tap(find.byKey(const ValueKey('campus-electricity')));
          await tester.pump();
          await tester.pump();
          await capture('building');
          await tapText(_room.buildName);
          expect(find.text('76.38'), findsOneWidget);
          await capture('electricity');
          power.offline = true;
          await tester.tap(find.byTooltip('刷新'));
          await capture('offline');
          expect(find.text('重试'), findsOneWidget);
          await tapCampus('overview');
          await tapCampus('electricity');
          expect(find.text('76.38'), findsOneWidget);
          expect(find.text('网络连接失败'), findsOneWidget);
          power.offline = false;
          await tapText('重试');

          await tapCampus('pickup');
          await capture('pickup-empty');
          const orders = ['20261212000001', '20261212000002'];
          final orderField = find.byType(TextField);
          for (final (index, order) in orders.indexed) {
            await tester.enterText(orderField, order);
            await tapText('查询');
            await capture(index == 0 ? 'collected' : 'pickup');
          }
          void expectPickupResult() {
            expect(
              tester.widget<TextField>(orderField).controller!.text,
              orders.last,
            );
            expect(find.text('309618'), findsOneWidget);
            expect(find.byTooltip('复制取件码'), findsOneWidget);
            expect(pickupRequests, orders);
          }

          expectPickupResult();
          await tapCampus('electricity');
          expect(find.text('76.38'), findsOneWidget);
          await tapCampus('pickup');
          expectPickupResult();
          await tapCampus('overview');
          expect(find.text('76.38 度'), findsOneWidget);
          final latestPickup = find.textContaining('最近查询 · 在柜中');
          await tester.dragUntilVisible(
            latestPickup,
            find.byType(ListView),
            const Offset(0, -200),
            maxIteration: 4,
          );
          await tester.pumpAndSettle();
          expect(latestPickup.hitTestable(), findsOneWidget);
          await capture('campus-populated');
          await tapMain('settings');
          await capture('settings');
          await tapText('宿舍房间号');
          await capture('edit');
          Navigator.of(tester.element(find.byType(SettingsScreen))).pop();
          await tester.pumpAndSettle();
          final context = tester.element(find.byType(SettingsScreen));
          showUpdateDialog(
            context,
            UpdateInfo(
              versionName: '1.1.2',
              versionCode: 23,
              apk: 'test.apk',
              sha256: '0' * 64,
              size: 114760867,
              publishedAt: DateTime.utc(2026, 11, 27, 8, 15),
              notes: '## 1.1.2\n### 新增\n- 课表每天静默同步一次。\n- 更新弹窗显示跨版本更新内容和发布时间。\n## 1.1.1\n### 修复\n- 修复历史日志重复显示的问题。',
            ),
          );
          await capture('update');
          expect(find.textContaining(RegExp(r'^发布时间 ')), findsOneWidget);
          await tapText('稍后');
          if (_review) {
            final bytes = await tester.runAsync(() async {
              final recorder = ui.PictureRecorder();
              final canvas = Canvas(recorder);
              final painter = TextPainter(
                textDirection: TextDirection.ltr,
                text: const TextSpan(
                  text: '3 + 6 = ?',
                  style: TextStyle(
                    fontFamily: 'Roboto',
                    fontSize: 44,
                    color: Color(0xFF244793),
                  ),
                ),
              )..layout();
              painter.paint(canvas, const Offset(20, 10));
              painter.dispose();
              final picture = recorder.endRecording();
              final image = await picture.toImage(240, 92);
              final png = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              image.dispose();
              picture.dispose();
              return png!.buffer.asUint8List();
            });
            if (bytes == null) fail('Missing test image');
            showCaptchaSheet(
              tester.element(find.byType(SettingsScreen)),
              CaptchaChallenge(uid: 'test', imageBytes: bytes),
            );
            await tester.pumpAndSettle();
            await tester.runAsync(() async {
              await precacheImage(
                MemoryImage(bytes),
                tester.element(find.byType(SettingsScreen)),
              );
            });
            await capture('captcha');
            Navigator.of(tester.element(find.byType(SettingsScreen))).pop();
            await tester.pumpAndSettle();
          }
          await tapMain('campus');
          await tapCampus('pickup');
          expectPickupResult();
          if (_review && id == '390-light') {
            await tapCampus('overview');
            await tapMain('today');
            var frameIndex = 0;
            Future<void> captureNavFrame() async {
              final index = (frameIndex++).toString().padLeft(2, '0');
              final name = 'nav/nav-frame-$index';
              expect(tester.takeException(), isNull, reason: name);
              await capturePng(name);
            }

            await captureNavFrame();
            for (final destination in ['week', 'study', 'campus', 'settings']) {
              await tester.tap(find.byKey(ValueKey('main-$destination')));
              await tester.pump();
              await captureNavFrame();
              for (var step = 0; step < 4; step++) {
                await tester.pump(const Duration(milliseconds: 70));
                await captureNavFrame();
              }
            }
          }
          await tester.pumpWidget(const SizedBox.shrink());
        }, () => client);
      });
    }
  }
}
