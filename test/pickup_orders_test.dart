import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/background/background_tasks_io.dart';
import 'package:newclass/data/pickup_api.dart';
import 'package:newclass/data/pickup_history.dart';
import 'package:newclass/data/pickup_orders.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _order = '2026121400000037';

PickupResult _result(String order) => PickupResult(
  orderSn: order,
  cabinet: null,
  pickupCode: '987654',
  saved: 0,
  otherCabinet: '',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('iOS account isolation', () {
    void account(String value) =>
        FlutterSecureStorage.setMockInitialValues({'academic_account': value});

    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      account('fixture-a');
    });
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test('history and last input stay with their owner', () async {
      final prefs = await SharedPreferences.getInstance();
      final history = PickupHistoryStore();
      Future<String?> last() =>
          withPickupStore((store) async => history.lastLocked(store));
      await prefs.setString('pickup_order_sn', '2026121400000001');
      await prefs.setString(
        'pickup_history',
        '[{"orderSn":"2026121400000001"}]',
      );
      expect(await history.load(), isEmpty);
      expect(await last(), isEmpty);
      await history.add(_result(_order));
      account('fixture-b');
      expect(await history.load(), isEmpty);
      expect(await last(), isEmpty);
      await history.clear();
      account('');
      expect(await history.add(_result(_order)), isEmpty);
      account(' fixture-a ');
      expect((await history.load()).single.orderSn, _order);
      expect(await last(), _order);
      expect(prefs.getString('pickup_order_sn'), '2026121400000001');
      expect(prefs.getString('pickup_history'), contains('2026121400000001'));
      expect(prefs.getKeys().join(), isNot(contains('fixture-')));
    });

    test(
      'switch during a manual query rejects writes, even on return',
      () async {
        final prefs = await SharedPreferences.getInstance();
        final owner = await currentPickupOwner();
        final history = PickupHistoryStore();
        Future<List<PickupHistoryEntry>> record() =>
            history.add(_result(_order), expected: owner);
        account('fixture-b');
        await prefs.setInt('settings.identity_revision', 1);
        expect(await record(), isEmpty);
        expect(await PickupHistoryStore().load(), isEmpty);
        account('fixture-a');
        await prefs.setInt('settings.identity_revision', 2);
        expect(await record(), isEmpty);
        expect(await PickupHistoryStore().load(), isEmpty);
      },
    );
  });

  test(
    'extracts only whole order candidates and limits after deduplication',
    () {
      final parsed = PickupOrders.parse(
        '手机号 13800138000，+8613800138000，取件码 987654\n'
        '取餐码：123456789123 订单编号：２０２６１２１４００００００３７ $_order\n'
        '电话 008613800138000 订单号: 1234567890\n'
        '123456789012345678901234567890123',
      );
      expect(parsed.orders, [_order, '1234567890']);
      expect(parsed.truncated, isFalse);
      expect(
        PickupOrders.parse('123456,12345678,13800138000,取件码 1234567890').orders,
        isEmpty,
      );
      final many = PickupOrders.parse(
        List.generate(9, (i) => '$_order$i $_order$i').join(','),
      );
      expect(
        many.orders,
        List.generate(PickupOrders.limit, (i) => '$_order$i'),
      );
      expect(many.truncated, isTrue);
    },
  );

  test(
    'upgrade cancels only old pickup jobs and preserves manual history',
    () async {
      const id = 'abcdef1234567890abcdef1234567890';
      const key = 'pickup_watch_v1';
      final prefs = await SharedPreferences.getInstance();
      await PickupHistoryStore().add(_result(_order));
      await prefs.setStringList(key, [
        'broken',
        jsonEncode({'id': id, 'order': _order, 'due': 123}),
        jsonEncode({'id': 'invalid', 'due': 456}),
      ]);
      await clearLegacyPickupChecks(
        cancel: (_) async => throw StateError('busy'),
      );
      expect(prefs.containsKey(key), isTrue);
      final cancelled = <String>[];
      await clearLegacyPickupChecks(
        cancel: (name) async => cancelled.add(name),
      );
      expect(cancelled, ['newclass.pickup.$id.123']);
      expect(prefs.containsKey(key), isFalse);
      expect((await PickupHistoryStore().load()).single.orderSn, _order);
      expect(prefs.getString(PickupHistoryStore.lastOrderKey), _order);
      await prefs.setStringList('$key.account', ['broken']);
      await clearLegacyPickupChecks();
      expect(prefs.containsKey('$key.account'), isFalse);
    },
  );
}
