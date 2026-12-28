import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:newclass/features/campus/campus_screen.dart';
import 'package:newclass/features/campus/campus_dining.dart';
import 'package:newclass/features/campus/campus_guide.dart';
import 'package:newclass/features/campus/campus_places.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('all handbook services resolve to their existing buildings', () {
    expect(diningRooms.length, 14);
    expect(diningRooms.where((r) => r.matches('桃苑1楼')).single.name, '嘉树园美食餐厅');
    expect(matchCampusRoom('桃苑1楼')?.name, '桃苑1号楼');
    expect(diningByPlace.length, 6);
    for (final r in diningRooms) {
      expect(matchCampusRoom(r.name)?.name, r.place);
      expect(searchCampusPlaces(r.building + r.floor).single.name, r.place);
    }
    expect(matchCampusRoom('心理咨询')?.name, '星魁楼');
    expect(matchCampusRoom('协大特色库')?.name, '协和图书馆');
    expect(matchCampusRoom('旗山急诊')?.name, '校医院');
  });
  testWidgets('campus to dining to map and back to building details', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(340, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CampusScreen(
            tab: CampusTab.overview,
            onSelected: (_) {},
            active: true,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    for (final topic in GuideTopic.values) {
      expect(find.text(topic.title), findsOneWidget);
    }
    Future<void> tap(String label) async {
      await t.tap(find.text(label));
      await t.pumpAndSettle();
    }

    await tap('校园餐厅');
    await t.enterText(find.byType(TextField), '随园');
    await t.pumpAndSettle();
    expect(find.textContaining('12:50'), findsOneWidget);
    await tap('在地图查看兰苑餐饮楼');
    await tap('查看本楼餐厅与营业时间');
    expect(find.textContaining('展园'), findsOneWidget);
    expect(find.textContaining('和熙园'), findsNothing);
  });
  testWidgets('lookup and contacts on narrow screen', (t) async {
    await t.binding.setSurfaceSize(const Size(320, 760));
    addTearDown(() => t.binding.setSurfaceSize(null));
    for (final topic in [
      GuideTopic.hospital,
      GuideTopic.support,
      GuideTopic.library,
    ]) {
      await t.pumpWidget(
        MaterialApp(key: ValueKey(topic), home: CampusGuide(topic)),
      );
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      if (topic == GuideTopic.hospital) {
        expect(find.textContaining('0591-22867671'), findsOneWidget);
      }
      if (topic == GuideTopic.support) {
        expect(find.textContaining('0591-22867181'), findsOneWidget);
      }
    }
    for (final e in {
      'tp311': '二楼综合书库',
      'H31': '三楼综合书库',
      'W': '一楼服务台',
    }.entries) {
      await t.enterText(find.byType(TextField), e.key);
      await t.pumpAndSettle();
      expect(find.textContaining(e.value), findsOneWidget);
    }
  });
}
