import 'dart:async';

import 'package:campus_bridge/campus_bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/app.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/data/schedule_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

class _Store extends SettingsStore {
  _Store(SharedPreferences prefs) : super(prefs, FakeCredentialStore());

  final reloads = <bool>[];
  bool failNextRead = false;
  Completer<void>? waitForRead;

  // 如果零延时自调度回归，让测试有界失败，避免卡住整个测试进程。
  @override
  bool get isConfigured => reloads.length < 20 && super.isConfigured;

  @override
  Future<void> reloadCaches({bool publish = false}) async {
    reloads.add(publish);
    if (failNextRead) {
      failNextRead = false;
      throw StateError('cache unavailable');
    }
    await waitForRead?.future;
    await super.reloadCaches(publish: publish);
  }
}

class _Service extends ScheduleService {
  _Service(_Store store)
    : super(store: store, widgets: WidgetPublisher(enabled: false));

  final checks = <int>[];
  Completer<bool>? pending;

  @override
  Future<bool> maybeDailySilentSync({DateTime? now}) {
    checks.add(store.revision);
    return pending?.future ?? Future.value(false);
  }
}

void main() {
  final android = TargetPlatformVariant.only(TargetPlatform.android);
  late _Store store;
  late _Service service;
  late DateTime now;

  Future<void> start(WidgetTester tester, {bool holdStartup = false}) async {
    SharedPreferences.setMockInitialValues({});
    store = _Store(await SharedPreferences.getInstance());
    await store.load();
    await store.saveSetup(account: 'test', password: 'dummy');
    if (holdStartup) store.waitForRead = Completer<void>();
    service = _Service(store);
    now = DateTime(2026, 12, 26, 12, 25);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(
      NewClassApp(
        store: store,
        scheduleService: service,
        widgets: service.widgets,
        now: () => now,
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> resume(WidgetTester tester) async {
    // 模拟相隔超过 2 秒的真实恢复，确保测试触及正在等待的任务。
    now = now.add(const Duration(seconds: 3));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 10));
  }

  testWidgets('启动发布一次缓存，启动中的恢复与静置都不重复排队', (tester) async {
    await start(tester, holdStartup: true);
    await resume(tester);
    expect(store.reloads, [true]);
    expect(service.checks, isEmpty);
    store.waitForRead!.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(store.reloads, [true]);
    expect(service.checks, [store.revision]);
    await tester.pumpWidget(const SizedBox());
  }, variant: android);

  testWidgets('缓存锁忙或静默同步未完成时只保留一轮，完成后可以再刷新', (tester) async {
    await start(tester);
    final gate = Completer<void>();
    final locked = withCacheLock(() => gate.future);
    service.pending = Completer<bool>();
    try {
      for (var i = 0; i < 5; i++) {
        await resume(tester);
      }
      expect(store.reloads, [true, false]);
      expect(service.checks, hasLength(1));
    } finally {
      gate.complete();
      await locked;
    }
    await tester.pump();
    await resume(tester);
    expect(store.reloads, [true, false]);
    expect(service.checks, hasLength(2));
    service.pending!.complete(false);
    await tester.pump();
    await resume(tester);
    expect(store.reloads, [true, false, false]);
    expect(service.checks, hasLength(3));
    await tester.pumpWidget(const SizedBox());
  }, variant: android);

  testWidgets('读取失败能恢复，换账号或卸载页面后丢弃旧回调', (tester) async {
    await start(tester);
    final original = store.revision;
    store.failNextRead = true;
    await resume(tester);
    expect(service.checks, [original]);
    final oldRead = store.waitForRead = Completer<void>();
    await resume(tester);
    await store.saveSetup(account: 'second', password: 'dummy');
    final newRead = store.waitForRead = Completer<void>();
    await resume(tester);
    oldRead.complete();
    await tester.pump();
    await resume(tester);
    expect(store.reloads, [true, false, false, false]);
    expect(service.checks, [original]);
    newRead.complete();
    await tester.pump();
    expect(service.checks, [original, store.revision]);
    final lastRead = store.waitForRead = Completer<void>();
    await resume(tester);
    await tester.pumpWidget(const SizedBox());
    lastRead.complete();
    await tester.pump();
    expect(service.checks, [original, store.revision]);
  }, variant: android);
}
