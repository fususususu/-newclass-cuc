import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/features/electricity/dorm_area.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeCredentials implements CredentialStore {
  @override
  Future<String?> readAccount() async => null;
  @override
  Future<String?> readPassword() async => null;
  @override
  Future<void> saveAccount(String value) async {}
  @override
  Future<void> savePassword(String value) async {}
  @override
  Future<String?> readScheduleCookies() async => null;
  @override
  Future<void> saveScheduleCookies(String value) async {}
  @override
  Future<void> clearScheduleCookies() async {}
  @override
  Future<void> clear() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('dormArea 默认河西，切换榕苑后持久化', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = SettingsStore(prefs, _FakeCredentials());
    await store.load();
    expect(store.dormArea, SettingsStore.dormAreaHexi);
    expect(store.isRongyuan, isFalse);

    var notified = 0;
    store.addListener(() => notified++);
    await store.setDormArea(SettingsStore.dormAreaRongyuan);
    expect(store.dormArea, SettingsStore.dormAreaRongyuan);
    expect(store.isRongyuan, isTrue);
    expect(notified, 1);
    expect(
      prefs.getString(SettingsStore.dormAreaKey),
      SettingsStore.dormAreaRongyuan,
    );

    final reloaded = SettingsStore(prefs, _FakeCredentials());
    await reloaded.load();
    expect(reloaded.dormArea, SettingsStore.dormAreaRongyuan);

    await store.setDormArea('invalid');
    expect(store.dormArea, SettingsStore.dormAreaRongyuan);
  });

  test('宿舍区说明文案区分师大与协和系统', () {
    final rongyuan = DormAreaText.electricityLines(
      SettingsStore.dormAreaRongyuan,
    ).join();
    expect(rongyuan, contains('工商银行'));
    expect(rongyuan, contains('0.533'));
    expect(rongyuan, contains('福建师范大学'));

    final hexi = DormAreaText.electricityLines(SettingsStore.dormAreaHexi)
        .join();
    expect(hexi, contains('协和'));
    expect(hexi, contains('协和智慧学工'));

    expect(
      DormAreaText.logisticsLines(SettingsStore.dormAreaRongyuan).join(),
      contains('福Star'),
    );
    final hexiLogistics = DormAreaText.logisticsLines(
      SettingsStore.dormAreaHexi,
    ).join();
    expect(hexiLogistics, contains('协和'));
    expect(hexiLogistics, isNot(contains('小程序')));
  });
}
