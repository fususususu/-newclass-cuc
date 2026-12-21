import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/features/calendar/official_calendar.dart';
import 'package:newclass/features/electricity/dorm_area.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

void main() {
  test('官网通知列表解析只留校历相关', () {
    const html = '''
<a href="/jw/2026/1118/c777a46241/page.htm" title="关于2026-2027学年第一学期期末考试工作安排的通知">x</a>
<a href="/jw/2026/0101/a/page.htm" title="学院召开教研交流研讨会">x</a>
<a href="https://cuc.fjnu.edu.cn/jw/2026/0801/b/page.htm">2026-2027学年校历</a>
''';
    final notices = parseOfficialNotices(html);
    expect(notices.length, 2);
    expect(notices.first.url, contains('c777a46241'));
    expect(notices.last.title, contains('校历'));
  });

  test('官网正文提取开学日，失败返回 null', () {
    expect(
      extractTermStart('学生于2027年2月21日报到注册，2月22日上课。'),
      DateTime(2027, 2, 21),
    );
    expect(extractTermStart('开学时间为2026年8月31日。'), DateTime(2026, 8, 31));
    expect(extractTermStart('暂无相关安排'), isNull);
  });

  test('榕苑楼栋榕1-榕15，河西可选加自定义', () {
    final rong = DormAreaText.buildings(SettingsStore.dormAreaRongyuan);
    expect(rong.length, 15);
    expect(rong.first, '榕1');
    expect(rong.last, '榕15');
    expect(
      DormAreaText.electricityTitle(SettingsStore.dormAreaRongyuan, '榕7'),
      '榕7水电 · 师大系统',
    );
    expect(
      DormAreaText.electricityTitle(SettingsStore.dormAreaHexi, '河西4#'),
      '河西4#水电 · 协和智慧学工',
    );
  });

  test('宿舍楼栋房间持久化，旧 dormArea 迁移兼容', () async {
    SharedPreferences.setMockInitialValues({
      SettingsStore.dormAreaKey: SettingsStore.dormAreaRongyuan,
    });
    final store = SettingsStore(
      await SharedPreferences.getInstance(),
      FakeCredentialStore(),
    );
    await store.load();
    expect(store.dormArea, SettingsStore.dormAreaRongyuan);
    expect(store.dormBuilding, isEmpty);
    await store.setDormBuilding('榕7');
    await store.setDormRoom('301');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(SettingsStore.dormBuildingKey), '榕7');
    expect(prefs.getString(SettingsStore.dormRoomKey), '301');
    await store.setDormArea(SettingsStore.dormAreaHexi);
    expect(store.dormBuilding, isEmpty);
  });
}
