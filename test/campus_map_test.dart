import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/features/campus/campus_map.dart';
import 'package:newclass/features/campus/campus_vector.dart';
import 'package:newclass/features/campus/campus_places.dart';
import 'package:newclass/features/schedule/schedule_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final marker = find.byKey(const ValueKey('campus-marker'));
  final viewer = find.byType(InteractiveViewer);

  test('不同缩放下每个可标记地点仅出现一次且分组保持可点击间距', () {
    expect(campusPlaces, hasLength(206));
    final marked = campusPlaces.where(showsMarker).toList();
    expect(marked.length, lessThan(campusPlaces.length));
    for (final scale in [1.0, 2.5, 8.0, 16.0]) {
      final groups = campusGroups(mapBounds(const Size(390, 600)), scale);
      expect(groups.values.expand((g) => g), unorderedEquals(marked));
      for (final a in groups.keys) {
        for (final b in groups.keys) {
          if (a != b) {
            expect((a - b).distance * scale, greaterThanOrEqualTo(32));
          }
        }
      }
    }
  });

  testWidgets('点击数字选择附近地点并隐藏和恢复标记', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: CampusMapPage()));
    await tester.pumpAndSettle();
    final rect = tester.getRect(viewer);
    final groups = campusGroups(mapBounds(rect.size), 1);
    final group = groups.entries.firstWhere(
      (e) => e.value.length > 1 && e.key.dy > 60,
    );
    await tester.tapAt(rect.topLeft + group.key);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.text('附近的 ${group.value.length} 个地点'), findsOneWidget);
    await tester.tap(find.text(group.value.first.name).last);
    await tester.pumpAndSettle();
    expect(marker, findsOneWidget);
    await tester.tap(find.byTooltip('隐藏标记'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('显示标记'), findsOneWidget);
    await tester.tap(find.byTooltip('显示标记'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('隐藏标记'), findsOneWidget);
  });

  test('图面标签位置在图内，名称和别名逐一可查', () {
    expect(campusPlaces.length, greaterThan(120));
    expect(
      campusPlaces.map((p) => (p.x, p.y)).toSet(),
      hasLength(campusPlaces.length),
    );
    for (final place in campusPlaces) {
      expect(place.x, inInclusiveRange(0, 1));
      expect(place.y, inInclusiveRange(0, 1));
      for (final term in place.terms) {
        expect(searchCampusPlaces(term), contains(place), reason: term);
      }
    }
    expect(
      searchCampusPlaces('田径场').where((p) => p.type == PlaceType.sport),
      hasLength(4),
    );
    expect(
      searchCampusPlaces('图书馆').map((p) => p.name),
      containsAll(['协和图书馆', '又玄图书馆']),
    );
    expect(searchCampusPlaces('协和图书馆').single.name, '协和图书馆');
    expect(searchCampusPlaces('餐厅'), hasLength(7));
    for (final name in [
      '花香园美食餐厅',
      '百草园美食餐厅',
      '翠竹园美食餐厅',
      '嘉树园餐厅',
      '桃李园美食餐厅',
      '槿灿园美食餐厅',
      '千叶园餐厅',
      '文化街美食餐厅',
      '溢香园美食餐厅',
      '随园餐厅',
      '展园美食餐厅',
      '行政楼教工餐厅',
      '协和学院和熙园餐厅',
      '协和学院和熙园美食餐厅',
    ]) {
      expect(
        searchCampusPlaces(name).single.type,
        PlaceType.food,
        reason: name,
      );
    }
    expect(searchCampusPlaces('榕苑').single.name, '榕苑');
    expect(searchCampusPlaces('李苑10号楼').single.name, '李苑10号楼');
    expect(searchCampusPlaces('李苑11号楼').single.name, '李苑11号楼');
    expect(searchCampusPlaces('兰苑11号楼').single.name, '兰苑11号楼');
    expect(searchCampusPlaces('A区').single.name, '榕苑');
    expect(searchCampusPlaces('B区').single.name, '桂苑');
    expect(searchCampusPlaces('C区').single.name, '桃苑');
    expect(searchCampusPlaces('D区').single.name, '李苑');
    expect(searchCampusPlaces('宝琛广场').single.name, '宝琛广场');
    expect(searchCampusPlaces('钟楼').single.name, '宝琛广场');
    expect(searchCampusPlaces('体科楼').single.name, '体育楼');
    expect(searchCampusPlaces('星雨剧场').single.name, '传播学院');
    expect(searchCampusPlaces('荷苑').single.name, '荷苑');
    expect(searchCampusPlaces('荷苑7号楼').single.name, '荷苑7号楼');
    expect(searchCampusPlaces('协和公寓5号楼').single.name, '荷苑5号楼');
    expect(searchCampusPlaces('星槎门').single.name, '星槎门');
    expect(searchCampusPlaces('星楼门').single.name, '星槎门');
    expect(searchCampusPlaces('建明76游泳馆').single.name, '建明76游泳馆');
    expect(searchCampusPlaces('实训中心').single.name, '实训中心');
    expect(searchCampusPlaces('实训中心').single.hexi, isFalse);
    expect(searchCampusPlaces('河西实训中心').single.name, '创新创业园G栋');
    expect(searchCampusPlaces('创业园').map((p) => p.name), contains('创新创业园'));
    expect(searchCampusPlaces('创业园').every((p) => p.hexi), isTrue);
    expect(searchCampusPlaces('实验中心').single.name, '实验中心');
    expect(searchCampusPlaces('工程中心').single.name, '实验中心');
    expect(searchCampusPlaces('湖前广场').single.name, '湖前广场');
    expect(searchCampusPlaces('国际教育学院').single.name, '协和行政楼');
    expect(searchCampusPlaces('马克思主义学院').single.name, '协和图书馆');
    expect(searchCampusPlaces('一站式学生社区服务大厅').single.name, '星魁楼');
    expect(searchCampusPlaces('正大门').single.name, '协和东门');
    expect(searchCampusPlaces('大学生创新创业园A栋').single.name, '创新创业园A栋');
    expect(searchCampusPlaces('大学生创新创业园B栋').single.name, '创新创业园B栋');
    expect(searchCampusPlaces('经济与法学系').single.name, '创新创业园C栋');
    expect(searchCampusPlaces('信息技术系').single.name, '创新创业园D栋');
    expect(searchCampusPlaces('管理学系').single.name, '创新创业园E栋');
    expect(searchCampusPlaces('马克思主义学院F栋').single.name, '创新创业园F栋');
    expect(searchCampusPlaces('文化产业系').single.name, '创新创业园G栋');
    expect(searchCampusPlaces('创业园H栋').single.name, '创新创业园H栋');
    expect(searchCampusPlaces('实验幼儿园').single.name, '实验幼儿园');
    expect(searchCampusPlaces('实验幼儿园').single.hexi, isTrue);
    expect(
      searchCampusPlaces('协和学院正大门对面幼儿园').single.name,
      '实验幼儿园',
    );
  });

  test('带房间号只匹配完整的楼名或别名，不猜测未知教室', () {
    expect(matchCampusRoom('河西A1-401')?.name, '河西A1楼');
    expect(matchCampusRoom('河西A2-102')?.name, '河西A2楼');
    expect(matchCampusRoom('河西Ｂ２－３０２')?.name, '河西B2楼');
    expect(matchCampusRoom('D3-301')?.name, '河西D3楼');
    expect(searchCampusPlaces('榕苑十五号楼').single.name, '榕苑15号楼');
    expect(searchCampusPlaces('桂苑16栋').single.name, '桂苑16号楼');
    expect(searchCampusPlaces('协和学院和熙园美食餐厅').single.name, '和熙园餐厅');
    expect(matchCampusRoom('河西B3-302')?.name, '河西B3楼');
    expect(matchCampusRoom('西区田径场')?.name, '西区田径场');
    expect(matchCampusRoom('机房七'), isNull);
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
    await tester.enterText(find.byType(TextField), 'AB楼');
    await tester.pumpAndSettle();
    await tester.tap(find.text('A、B楼'));
    await tester.pumpAndSettle();
    void checkMarker() {
      final rect = tester.getRect(viewer);
      final image = tester.getRect(find.byKey(const ValueKey('campus-vector')));
      expect(image.width, greaterThan(rect.width));
      final expected =
          mapPoint(mapBounds(image.size), campusPlaces.first) + image.topLeft;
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
    for (final room in ['河西B2-401', '1316', '未知楼109', '', '停课']) {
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
        if (room == '河西B2-401') {
          expect(find.text('河西B2楼'), findsOneWidget);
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
