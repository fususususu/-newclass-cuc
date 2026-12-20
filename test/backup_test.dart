import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/schedule/schedule_preferences.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/update/update_settings.dart';
import 'package:newclass/core/widgets/widget_options.dart';
import 'package:newclass/data/update_service.dart';
import 'package:newclass/features/backup/backup_data.dart';
import 'package:newclass/features/backup/backup_service.dart';
import 'package:newclass/features/schedule/cat_profile.dart';
import 'package:newclass/features/schedule/home_layout.dart';
import 'package:newclass/theme/appearance.dart';
import 'package:newclass/theme/background_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

typedef _Json = Map<String, dynamic>;
const _sourceStyle = BackgroundStyle(zoom: 2, blur: 5, brightness: -.2, x: .25);
const _times = SchedulePreferences(
  mode: BellMode.custom,
  teacher: true,
  weekends: false,
  opacity: .75,
  profiles: {
    BellMode.custom: {
      '1,2': '08:00-09:30',
      '3,4': '10:00-11:30',
      '5,6': '14:00-15:40',
      '7,8': '16:00-17:40',
      '9,10': '18:30-20:10',
    },
    BellMode.winter: {'1,2': '08:10-09:50'},
  },
);
final _all = BackupItem.values.toSet();
final _invalid = throwsA(isA<BackupError>());
final _rolledBack = throwsA(
  isA<BackupError>().having((e) => e.message, 'message', contains('已回滚')),
);

ScheduleData _term(String semester) => ScheduleData(
  semester: semester,
  timeModeId: '',
  weekdays: ScheduleData.weekdayNames,
  slots: ScheduleSlot.fallback,
  notes: const [],
  fetchedAt: DateTime(2026, 8, 1),
  courses: const [
    Course(name: '本机课程', day: 1, sections: [1, 2], weeks: [1]),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const widgetChannel = MethodChannel('home_widget');
  late SharedPreferences prefs;
  late SettingsStore store;
  late FakeCredentialStore credentials;
  late BackupService service;
  late _Json widgets;
  late String owner, catKey;
  final failingWrites = <String>[];
  var changeIdentity = false;
  final widgetWrites = <String>[];

  Map<String, Object?> snapshot() => {
    for (final k in prefs.getKeys()) k: prefs.get(k),
  };
  Future<BackupData> capture({bool encrypted = false}) =>
      service.capture(_all, includeCredentials: encrypted);
  _Json profile() => jsonDecode(prefs.getString(catKey)!) as _Json;

  setUp(() async {
    final layout = homeLayout.value;
    final palette = appPalette.value;
    final background = appBackground.value;
    final changes = UpdateSettings.changes.value;
    addTearDown(() {
      homeLayout.value = layout;
      appPalette.value = palette;
      appBackground.value = background;
      UpdateSettings.changes.value = changes;
    });
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    credentials = FakeCredentialStore();
    store = SettingsStore(prefs, credentials);
    await store.saveSetup(
      account: 'test-owner',
      password: ' mock-credential ',
      roomNo: '985271',
    );
    owner = sha256.convert(utf8.encode(store.account)).toString();
    catKey = catProfileKey(store.account);
    service = BackupService(store);
    widgetWrites.clear();
    failingWrites.clear();
    changeIdentity = false;
    widgets = {
      'widget_palette': 'auto:mint',
      'widget_opacity': 72,
      'widget_show_tomorrow': false,
      WidgetOptions.globalKey: jsonEncode({
        'font': 115,
        'radius': 12,
        'mode': 'image',
        'image': 'AQIDBA==',
        'weather': false,
        'tasks': true,
        'trend': false,
      }),
      WidgetOptions.key(42): 'private-marker',
    };
    messenger.setMockMethodCallHandler(widgetChannel, (call) async {
      final args = call.arguments as Map;
      final key = args['id'] as String?;
      if (call.method == 'getWidgetData') return widgets[key];
      if (call.method == 'saveWidgetData') {
        widgetWrites.add(key!);
        if (args['data'] == null) {
          widgets.remove(key);
        } else {
          widgets[key] = args['data'];
        }
        if (changeIdentity) {
          changeIdentity = false;
          await prefs.setInt('settings.identity_revision', store.revision + 1);
        }
        if (failingWrites.isNotEmpty && failingWrites.first == key) {
          failingWrites.removeAt(0);
          return false;
        }
      }
      return true;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(widgetChannel, null);
    store.dispose();
  });

  Future<void> seed() async {
    await prefs.setString('app_palette', 'mint');
    await prefs.setStringList('home.modules.v1', ['tasks', '-weather']);
    await prefs.setString(
      appBackgroundKey,
      jsonEncode({..._sourceStyle.toJson(), 'image': 'local-only.jpg'}),
    );
    await store.saveSchedulePreferences(_times);
    await prefs.setString(
      catKey,
      jsonEncode({
        'enabled': false,
        'nickname': '橘子',
        'role': 'ginger',
        'rewarded': ['a' * 64],
      }),
    );
    await prefs.setBool('update.automatic', false);
    await prefs.setString('update.route', UpdateRoute.ipv6.host);
    for (final key in [
      'friends.v1.$owner',
      'tasks.v1.$owner',
      'calendar.custom.v1',
      'cache.power_history',
      'pickup.history',
      'jwgl_cookies',
      'academic_password',
      'update.release',
      'schedule.preferences.other',
    ]) {
      await prefs.setString(key, 'private-marker');
    }
    await prefs.setInt('update.skipped', 54321);
  }

  test(
    'ordinary and encrypted documents share only the five allowed settings',
    () async {
      await seed();
      await store.saveSchedule(_term('2025-2026-2'));
      await store.saveSchedule(_term('2026-2027-1'));
      final plain = await capture();
      final secure = await capture(encrypted: true);
      final root = jsonDecode(plain.encode()) as _Json;
      final protected = jsonDecode(secure.encode()) as _Json;
      expect(root.keys, unorderedEquals(['version', 'items']));
      expect(
        protected.keys,
        unorderedEquals(['version', 'items', 'credentials']),
      );
      expect(
        (protected['credentials'] as Map).keys,
        unorderedEquals(['account', 'password']),
      );
      expect(secure.settings, plain.settings);
      expect(plain.account, isNull);
      expect(plain.password, isNull);
      expect(plain.items, _all);
      expect(() => plain.items.clear(), throwsUnsupportedError);
      expect(plain.settings['preferences'], _times.toJson());
      expect(plain.settings['appearance']['background'], _sourceStyle.toJson());
      expect(plain.settings['cat'], {'enabled': false, 'nickname': '橘子'});
      expect(plain.settings['updates'], {
        'automatic': false,
        'route': UpdateRoute.ipv6.host,
      });
      expect(plain.settings.containsKey('reminders'), isFalse);
      expect(plain.settings['widgets'], {
        'palette': 'auto:mint',
        'opacity': 72,
        'tomorrow': false,
        'font': 115,
        'radius': 12,
        'mode': 'image',
        'weather': false,
        'tasks': true,
        'trend': false,
      });
      for (final marker in [
        store.account,
        store.password.trim(),
        owner,
        store.roomNo,
        'private-marker',
        '本机课程',
        '2026-2027-1',
        '2025-2026-2',
        'local-only.jpg',
        'AQIDBA==',
        'a' * 64,
        'rewarded',
        'role',
        '54321',
        WidgetOptions.key(42),
      ]) {
        expect(plain.encode().contains(marker), isFalse);
      }
      final decoded = BackupData.decode(secure.encode(), encrypted: true);
      expect(
        decoded.account == store.account && decoded.password == store.password,
        isTrue,
      );
      expect(
        () => BackupData.decode(secure.encode(), encrypted: false),
        _invalid,
      );
      expect(
        () => BackupData.decode(plain.encode(), encrypted: true),
        _invalid,
      );
      expect(widgetWrites, isEmpty);
    },
  );

  test(
    'old v1 codes skip retired settings without re-exporting them',
    () async {
      for (final encrypted in [false, true]) {
        final current = await capture(encrypted: encrypted);
        final root = jsonDecode(current.encode()) as _Json;
        root['items']['reminders'] = {'course': true, 'live': true};
        final data = BackupData.decode(jsonEncode(root), encrypted: encrypted);
        expect(data.encode(), current.encode());
        root['items'] = {'reminders': {}};
        final empty = BackupData.decode(jsonEncode(root), encrypted: encrypted);
        expect(empty.items, isEmpty);
        final before = snapshot();
        await service.apply(empty, empty.items);
        expect(snapshot(), before);
      }
    },
  );

  test(
    'rejects incomplete credentials, empty selections and legacy documents',
    () async {
      final data = await capture(encrypted: true);
      for (final invalid in [
        null,
        {},
        {'account': 'x'},
        {'password': 'x'},
        {'account': ' ', 'password': 'x'},
        {'account': 'x', 'password': ''},
        {'account': 'x', 'password': 'y', 'roomNo': '999'},
      ]) {
        final root = jsonDecode(data.encode()) as _Json;
        root['credentials'] = invalid;
        expect(
          () => BackupData.decode(jsonEncode(root), encrypted: true),
          _invalid,
        );
      }
      for (final encrypted in [false, true]) {
        await expectLater(
          service.capture({}, includeCredentials: encrypted),
          _invalid,
        );
      }
      for (final document in [
        '{',
        '[]',
        '{"version":1,"items":{}}',
        '{"version":1,"items":{},"owner":"x","created":"2026-01-01"}',
      ]) {
        expect(() => BackupData.decode(document, encrypted: false), _invalid);
      }
      store.password = '';
      await expectLater(capture(encrypted: true), _invalid);
      expect((await capture()).password, isNull);
    },
  );

  test('rejects extra sections, nested fields, illegal values and overlapping schedules', () async {
    await seed();
    for (final encrypted in [false, true]) {
      final data = await capture(encrypted: encrypted);
      for (final corrupt in <void Function(_Json)>[
        (d) => d['version'] = 2,
        (d) => d['owner'] = 'x',
        (d) => d['items']['schedule'] = {},
        (d) => d['items']['appearance']['background']['image'] = 'source.jpg',
        (d) => d['items']['appearance']['background']['zoom'] = 5,
        (d) => d['items']['appearance']['layout'] = ['tasks', '-tasks'],
        (d) => d['items']['appearance']['palette'] = 'unknown',
        (d) => d['items']['preferences']['profiles']['school'] = {},
        (d) => d['items']['preferences']['profiles']['custom']['credentials'] =
            '08:00-09:30',
        (d) => d['items']['preferences']['profiles']['custom']['-1'] =
            '08:00-09:30',
        (d) => d['items']['preferences']['profiles']['custom']['2,3'] =
            '09:30-10:00',
        (d) => d['items']['preferences']['profiles']['custom']['1,2'] =
            '08:00-10:30',
        (d) => d['items']['preferences']['profiles']['custom']['1,2'] =
            '25:00-25:40',
        (d) => d['items']['preferences']['profiles']['custom']['1,2'] = {
          'time': '08:00-09:30',
        },
        (d) => d['items']['preferences']['opacity'] = .1,
        (d) => d['items']['widgets']['image'] = 'AQID',
        (d) => d['items']['widgets']['id'] = 42,
        (d) => d['items']['widgets']['palette'] = 'other:mint',
        (d) => d['items']['widgets']['radius'] = 99,
        (d) => d['items']['cat']['rewarded'] = [],
        (d) => d['items']['cat']['role'] = 'ginger',
        (d) => d['items']['cat']['nickname'] = '../photo',
        (d) => d['items']['updates']['route'] = 'unknown.invalid',
        (d) => d['items']['updates']['skipped'] = 1,
      ]) {
        final root = jsonDecode(data.encode()) as _Json;
        corrupt(root);
        expect(
          () => BackupData.decode(jsonEncode(root), encrypted: encrypted),
          _invalid,
        );
      }
    }
    await prefs.setString(
      store.schedulePreferencesKey,
      jsonEncode({
        ..._times.toJson(),
        'profiles': {
          'custom': {'account': '08:00-09:30'},
        },
      }),
    );
    await expectLater(capture(), _invalid);
  });

  test('ordinary restore across accounts preserves local records, both photos and cat rewards', () async {
    await seed();
    final data = BackupData.decode(
      (await capture()).encode(),
      encrypted: false,
    );
    await store.updateAccount('target');
    await store.saveSchedule(_term('2025-2026-2'));
    await store.saveSchedule(_term('2026-2027-1'));
    await store.saveEdits(
      store.edits.add(
        const Course(name: '本机编辑', day: 3, sections: [1], weeks: [1]),
      ),
    );
    final target = catProfileKey(store.account);
    final rewards = ['b' * 64, 'c' * 64, 'd' * 64];
    await prefs.setString(
      target,
      jsonEncode({
        'enabled': true,
        'nickname': '小猫',
        'role': 'silver',
        'rewarded': rewards,
      }),
    );
    await prefs.setString('app_palette', 'cream');
    await prefs.setStringList('home.modules.v1', ['weather']);
    await prefs.setString(
      appBackgroundKey,
      jsonEncode({'image': 'target.jpg'}),
    );
    await prefs.setBool('update.automatic', true);
    await prefs.setString('update.route', '');
    widgets[WidgetOptions.globalKey] = jsonEncode({
      'image': 'BAUG',
      'mode': 'card',
    });
    widgets.remove('widget_opacity');
    final before = snapshot();
    final revision = UpdateSettings.changes.value;
    await service.apply(data, data.items);
    await prefs.reload();
    for (final key in before.keys.toSet().difference({
      target,
      'app_palette',
      'home.modules.v1',
      appBackgroundKey,
      store.schedulePreferencesKey,
      'update.automatic',
      'update.route',
    })) {
      expect(prefs.get(key), before[key]);
    }
    expect(
      store.schedule!.courses.map((c) => c.name),
      unorderedEquals(['本机编辑', '本机课程']),
    );
    expect(store.scheduleArchives.single.semester, '2025-2026-2');
    expect(store.schedulePreferences.toJson(), _times.toJson());
    expect(store.schedule!.slots.first.timeRange, '08:00-09:30');
    expect(appPalette.value, 'mint');
    expect(homeLayout.value.order.first, HomeModule.tasks);
    expect(homeLayout.value.hidden, contains(HomeModule.weather));
    expect(appBackground.value.style.zoom, 2);
    expect(
      jsonDecode(prefs.getString(appBackgroundKey)!)['image'],
      'target.jpg',
    );
    expect(jsonDecode(prefs.getString(target)!), {
      'nickname': '橘子',
      'enabled': false,
      'role': 'silver',
      'rewarded': rewards,
    });
    expect(UpdateSettings.changes.value, revision + 1);
    expect(UpdateSettings(prefs).automatic, false);
    expect(UpdateSettings(prefs).route, UpdateRoute.ipv6);
    final options = await WidgetOptions.load(null);
    expect(options.opacity, 72);
    expect(options.mode, 'image');
    expect(options.image, [4, 5, 6]);
    expect(widgets[WidgetOptions.key(42)], 'private-marker');
    expect(widgetWrites, isNot(contains(WidgetOptions.key(42))));
  });

  test('cancellation, invalid selection and restore of a subset never write unrelated keys', () async {
    await seed();
    final data = await service.capture({
      BackupItem.cat,
      BackupItem.widgets,
    }, includeCredentials: false);
    await prefs.remove(catKey);
    widgets.remove(WidgetOptions.globalKey);
    final before = snapshot();
    await service.apply(data, {});
    await expectLater(
      service.apply(data, {BackupItem.cat, BackupItem.preferences}),
      _invalid,
    );
    expect(snapshot(), before);
    await service.apply(data, {BackupItem.cat});
    expect(profile()['nickname'], '橘子');
    expect(profile()['rewarded'], isEmpty);
    expect(widgetWrites, isEmpty);
    await service.apply(data, {BackupItem.widgets});
    expect((await WidgetOptions.load(null)).mode, 'card');
  });

  test('credentials are never written and mismatched accounts cannot apply settings', () async {
    await seed();
    final data = await capture(encrypted: true);
    await store.updatePassword('different-local-value');
    await prefs.remove(catKey);
    await service.apply(data, {BackupItem.cat});
    expect(credentials.password == 'different-local-value', true);
    expect(profile()['nickname'], '橘子');
    await store.updateAccount('different-owner');
    final before = snapshot();
    await expectLater(service.apply(data, data.items), _invalid);
    expect(snapshot(), before);
    expect(credentials.account == 'different-owner', true);
    expect(widgetWrites, isEmpty);
  });

  test(
    'identity changes during a write roll back only the selected settings',
    () async {
      final data = await capture();
      final before = snapshot();
      final oldWidgets = Map.of(widgets);
      changeIdentity = true;
      await expectLater(
        service.apply(data, {
          BackupItem.cat,
          BackupItem.updates,
          BackupItem.widgets,
        }),
        _rolledBack,
      );
      await prefs.reload();
      expect(snapshot(), {
        ...before,
        'settings.identity_revision': store.revision + 1,
      });
      expect(widgets, oldWidgets);
    },
  );

  test('queued capture and apply abort on account changes and stale persisted revisions', () async {
    final data = await capture();
    final switchAccount = store.updateAccount('next-owner');
    final reading = expectLater(capture(), _invalid);
    final writing = expectLater(service.apply(data, data.items), _invalid);
    await Future.wait([switchAccount, reading, writing]);
    await prefs.setInt('settings.identity_revision', store.revision + 1);
    await expectLater(capture(), _invalid);
    await expectLater(service.apply(data, data.items), _invalid);
    expect(widgetWrites, isEmpty);
    expect(prefs.containsKey(store.schedulePreferencesKey), false);
  });

  test(
    'partial widget writes roll back all stores, including absent keys',
    () async {
      await seed();
      final data = await capture();
      await prefs.remove(catKey);
      await prefs.remove(appBackgroundKey);
      await prefs.setString('app_palette', 'cream');
      await prefs.setStringList('home.modules.v1', ['agenda']);
      await store.saveSchedulePreferences(const SchedulePreferences());
      await prefs.setBool('update.automatic', true);
      widgets.remove('widget_opacity');
      widgets['widget_palette'] = 'system';
      widgets[WidgetOptions.globalKey] = jsonEncode({
        'image': 'BAUG',
        'mode': 'card',
      });
      final before = snapshot();
      final oldWidgets = Map.of(widgets);
      final changes = UpdateSettings.changes.value;
      for (final key in ['widget_opacity', WidgetOptions.globalKey]) {
        failingWrites.add(key);
        await expectLater(service.apply(data, data.items), _rolledBack);
        await prefs.reload();
        expect(snapshot(), before);
        expect(widgets, oldWidgets);
        expect(UpdateSettings.changes.value, changes);
        expect(store.schedulePreferences.teacher, false);
      }
      failingWrites.addAll(['widget_opacity', 'widget_opacity']);
      await expectLater(
        service.apply(data, data.items),
        throwsA(
          isA<BackupError>().having(
            (e) => e.message,
            'message',
            contains('回滚未完成'),
          ),
        ),
      );
      expect(snapshot(), before);
      expect(widgets, oldWidgets);
    },
  );
}
