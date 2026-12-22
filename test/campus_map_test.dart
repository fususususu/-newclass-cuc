import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/features/campus/campus_map.dart';
import 'package:newclass/features/campus/campus_map_image.dart';
import 'package:newclass/features/campus/campus_places.dart';
import 'package:newclass/features/schedule/schedule_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final marker = find.byKey(const ValueKey('campus-marker'));
  final viewer = find.byType(InteractiveViewer);

  test('图面标签位置在图内，名称和别名逐一可查', () {
    expect(campusPlaces, hasLength(41));
    expect(
      campusPlaces.map((p) => (p.x, p.y)).toSet(),
      hasLength(campusPlaces.length),
    );
    for (final place in campusPlaces) {
      expect(place.x, inInclusiveRange(0, 1));
      expect(place.y, inInclusiveRange(0, 1));
      for (final term in place.terms) {
        expect(searchCampusPlaces(term), [place], reason: term);
      }
    }
    expect(searchCampusPlaces('田径场'), hasLength(3));
    expect(searchCampusPlaces('图书馆').map((p) => p.name), ['图书馆']);
    expect(searchCampusPlaces('协和图书馆').single.name, '协和图书馆');
    expect(searchCampusPlaces('餐厅'), hasLength(4));
    expect(searchCampusPlaces('榕苑').single.name, '榕苑');
  });

  test('带房间号只匹配完整的楼名或别名，不猜测未知教室', () {
    expect(matchCampusRoom('河西A1-401')?.name, 'A、B楼');
    expect(matchCampusRoom('河西B3-302')?.name, 'A、B楼');
    expect(matchCampusRoom('西区田径场')?.name, '西区田径场');
    expect(matchCampusRoom('机房七')?.name, '实验楼');
    for (final room in ['', '教', 'A、B楼/C楼', 'IM201', '1316', '未知楼109']) {
      expect(matchCampusRoom(room), isNull, reason: room);
    }
    expect(searchCampusPlaces('A、B楼/C楼').map((p) => p.name), ['A、B楼', 'C楼']);
    expect(searchCampusPlaces('1316').length, greaterThan(1));
    expect(searchCampusPlaces('IM201'), searchCampusPlaces('1316'));
    expect(searchCampusPlaces('未知楼109'), isEmpty);
  });

  testWidgets('搜索别名、选择、平移、旋转和复位时高亮对准绘制区域', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const MaterialApp(home: CampusMapPage()));
    await tester.enterText(find.byType(TextField), '河西A1');
    await tester.pumpAndSettle();
    await tester.tap(find.text('A、B楼'));
    await tester.pumpAndSettle();
    void checkMarker() {
      final rect = tester.getRect(viewer);
      final image = tester.getRect(
        find.image(MemoryImage(campusMapImageBytes)),
      );
      expect(image.width, closeTo(rect.width * 4, .01));
      final scale = image.width / 1080 < image.height / 1527
          ? image.width / 1080
          : image.height / 1527;
      final expected =
          image.center + const Offset(237 - 540, 1153 - 763.5) * scale;
      expect(tester.getCenter(marker), offsetMoreOrLessEquals(expected));
      expect(rect.contains(expected), isTrue);
    }

    checkMarker();
    await tester.drag(viewer, const Offset(-45, 30));
    await tester.pumpAndSettle();
    checkMarker();
    await tester.binding.setSurfaceSize(const Size(844, 390));
    await tester.pumpAndSettle();
    checkMarker();
    await tester.tap(find.byTooltip('复位'));
    await tester.pumpAndSettle();
    expect(marker, findsNothing);
    expect(
      tester
          .widget<InteractiveViewer>(viewer)
          .transformationController!
          .value
          .isIdentity(),
      isTrue,
    );
  });

  testWidgets('收藏持久化、按账号隔离并可移除', (tester) async {
    final store = SettingsStore(
      await SharedPreferences.getInstance(),
      FakeCredentialStore()..account = 'first',
    );
    await store.load();
    Future<void> open() async {
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: store,
          child: const MaterialApp(home: CampusMapPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('我的收藏'));
      await tester.pumpAndSettle();
    }

    await open();
    expect(find.text('还没有收藏的地点'), findsOneWidget);
    await tester.tap(find.byTooltip('全部地点'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('收藏A、B楼'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await open();
    await tester.tap(find.text('A、B楼'));
    await tester.pumpAndSettle();
    expect(marker, findsOneWidget);
    expect(find.byTooltip('取消收藏A、B楼'), findsOneWidget);
    await store.updateAccount('second');
    await tester.pumpAndSettle();
    await open();
    expect(find.text('还没有收藏的地点'), findsOneWidget);
    await store.updateAccount('first');
    await tester.pumpAndSettle();
    await open();
    await tester.tap(find.byTooltip('取消收藏A、B楼'));
    await tester.pumpAndSettle();
    expect(find.text('还没有收藏的地点'), findsOneWidget);
  });

  testWidgets('课程详情直接定位楼名，模糊教室显示候选，未知地点可以重搜', (tester) async {
    final store = SettingsStore(
      await SharedPreferences.getInstance(),
      FakeCredentialStore(),
    );
    await store.load();
    for (final room in ['河西A1-401', '1316', '未知楼109', '', '停课']) {
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: store,
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => showCourseDetails(
                    context,
                    Course(
                      name: '测试课程',
                      day: 1,
                      sections: [1],
                      weeks: [1],
                      room: room,
                    ),
                    1,
                  ),
                  child: const Text('查看课程'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('查看课程'));
      await tester.pumpAndSettle();
      final link = find.byTooltip('在校园地图中查看');
      if (room.isEmpty || room == '停课') {
        expect(link, findsNothing);
      } else {
        await tester.tap(link);
        await tester.pumpAndSettle();
        if (room == '河西A1-401') {
          expect(find.text('A、B楼'), findsOneWidget);
          expect(marker, findsOneWidget);
        } else if (room == '1316') {
          expect(marker, findsNothing);
          expect(find.text('A、B楼'), findsOneWidget);
          expect(find.text('C楼'), findsOneWidget);
          await tester.tap(find.text('A、B楼'));
          await tester.pumpAndSettle();
          expect(marker, findsOneWidget);
        } else {
          expect(marker, findsNothing);
          expect(find.textContaining('未找到匹配地点'), findsOneWidget);
          await tester.enterText(find.byType(TextField), '星波湖');
          await tester.pumpAndSettle();
          expect(find.text('星波湖'), findsWidgets);
        }
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('测试课程'), findsOneWidget);
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
  });
}
