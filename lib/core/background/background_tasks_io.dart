import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:campus_bridge/campus_bridge.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import '../../data/electricity_api.dart';
import '../../data/electricity_service.dart';
import '../../data/schedule_api.dart';
import '../../features/weather/weather_service.dart';
import '../storage/settings_store.dart';
import '../schedule/sync_window.dart';
import '../widgets/widget_data.dart';
import 'background_diagnostics.dart';

const _backgroundTaskName = 'electricity-refresh';
const _backgroundTaskUniqueName = 'newclass.electricity.periodic';

@pragma('vm:entry-point')
void backgroundCallbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    DartPluginRegistrant.ensureInitialized();
    try {
      if (task == _backgroundTaskName) {
        await _refreshWidgets(
          electricityOnly: inputData?['electricityOnly'] == true,
        );
      }
    } catch (_) {
      // Keep the previous cache on any failure.
    }
    return true;
  });
}

Future<void> _refreshWidgets({bool electricityOnly = false}) async {
  final weather = electricityOnly
      ? Future<void>.value()
      : refreshWeatherIfNeeded().catchError((_) {});
  final prefs = await SharedPreferences.getInstance();
  final store = SettingsStore(
    prefs,
    SecureCredentialStore(),
    widgets: WidgetPublisher(),
  );
  try {
    await store.load();
    await runBackgroundRefresh(store, electricityOnly: electricityOnly);
  } finally {
    store.dispose();
    await weather;
  }
}

// ElectricityService normally marks failures immediately. Here defer that
// error flag until the journal confirms the same room is still selected.
class _WorkerWidgets extends WidgetPublisher {
  _WorkerWidgets(bool enabled) : super(enabled: enabled);

  @override
  Future<void> setError({required bool schedule, required bool failed}) async {
    if (!failed) await super.setError(schedule: schedule, failed: false);
  }
}

RefreshOutcome _failure(Object error) => switch (error) {
  ScheduleSessionExpiredException() ||
  LoginException() => RefreshOutcome.expired,
  TimeoutException() ||
  SocketException() ||
  ElectricityNetworkException() ||
  ScheduleNetworkException() => RefreshOutcome.network,
  AmbiguousRoomException() => RefreshOutcome.ambiguousRoom,
  ElectricityException() || ScheduleException() => RefreshOutcome.service,
  _ => RefreshOutcome.localFailure,
};

/// Runs for both the periodic worker and the electricity widget's one-off work.
Future<void> runBackgroundRefresh(
  SettingsStore store, {
  DateTime Function() clock = DateTime.now,
  ScheduleApi Function() scheduleApi = ScheduleApi.new,
  ElectricityApi Function() electricityApi = ElectricityApi.new,
  bool electricityOnly = false,
}) async {
  final journal = RefreshJournal(store, clock());
  if (!electricityOnly) {
    await _refreshScheduleIfDue(store, journal, scheduleApi, clock);
  }
  if (!store.hasValidRoom) {
    await journal.record(schedule: false, outcome: RefreshOutcome.unconfigured);
    return;
  }
  final attempt = DateTime.now();
  ElectricityApi? api;
  try {
    api = electricityApi();
    final balance = await ElectricityService(
      api: api,
      store: store,
      widgets: _WorkerWidgets(store.widgets?.enabled == true),
    ).refreshWorker(
      () => journal.record(
        schedule: false,
        outcome: RefreshOutcome.started,
        attemptedAt: attempt,
      ),
    );
    await journal.record(
      schedule: false,
      outcome: RefreshOutcome.success,
      attemptedAt: attempt,
      succeededAt: balance.fetchedAt,
    );
  } on ElectricityBusyException {
    // The running request owns both the journal entry and the widget state.
    return;
  } catch (error) {
    await journal.record(
      schedule: false,
      outcome: _failure(error),
      attemptedAt: attempt,
      onCurrentFailure: () async =>
          store.widgets?.setError(schedule: false, failed: true),
    );
  } finally {
    api?.close();
  }
}

Future<void> _refreshScheduleIfDue(
  SettingsStore store,
  RefreshJournal journal,
  ScheduleApi Function() createApi,
  DateTime Function() clock,
) async {
  ScheduleApi? api;
  RefreshLease? lease;
  DateTime? attempt;
  try {
    if (!store.isConfigured) {
      await journal.record(
        schedule: true,
        outcome: RefreshOutcome.unconfigured,
      );
      return;
    }
    final checked = clock();
    if (ScheduleWindow.paused(checked)) {
      await journal.record(schedule: true, outcome: RefreshOutcome.nightPause);
      return;
    }
    lease = await store.claimRefresh(
      schedule: true,
      expectedRevision: store.revision,
      dailyAt: checked,
    );
    if (lease == null) {
      await journal.record(schedule: true, outcome: RefreshOutcome.notDue);
      return;
    }
    final cookies = await store.readScheduleCookies();
    api = createApi();
    api.importCookiesJson(cookies ?? '');
    if (!api.hasCookies) {
      await journal.record(schedule: true, outcome: RefreshOutcome.noSession);
      return;
    }
    final now = clock();
    if (ScheduleWindow.paused(now)) throw const SchedulePausedException();
    if (!await journal.beginSchedule(now)) {
      await journal.record(schedule: true, outcome: RefreshOutcome.notDue);
      return;
    }
    attempt = now;
    final data = await api.fetchSchedule();
    await store.saveSchedule(
      data,
      lease: lease,
      expectedRevision: lease.revision,
      cookies: api.exportCookiesJson(),
    );
    // saveSchedule can silently reject a response older than the latest cache.
    final saved = identical(store.originalSchedule, data);
    await journal.record(
      schedule: true,
      attemptedAt: attempt,
      outcome: saved ? RefreshOutcome.success : RefreshOutcome.superseded,
      succeededAt: saved ? data.fetchedAt : null,
    );
  } on ScheduleReviewRequired {
    if (lease != null && attempt != null) {
      await store.markScheduleAutoSyncAttempt(attempt, lease: lease);
    }
    await journal.record(
      schedule: true,
      outcome: RefreshOutcome.service,
      attemptedAt: attempt,
    );
  } on SchedulePausedException {
    await journal.record(
      schedule: true,
      outcome: RefreshOutcome.nightPause,
      attemptedAt: attempt,
    );
  } catch (error) {
    // Only an expired cookie benefits from foreground reauthentication.
    if (lease != null && attempt != null &&
        error is! ScheduleSessionExpiredException) {
      await store.markScheduleAutoSyncAttempt(attempt, lease: lease);
    }
    await journal.record(
      schedule: true,
      outcome: _failure(error),
      attemptedAt: attempt,
      onCurrentFailure: () async =>
          store.widgets?.setError(schedule: true, failed: true),
    );
  } finally {
    api?.close();
    if (lease != null) await store.releaseRefresh(lease);
  }
}

// iOS uses BGAppRefreshTask, registered by Runner. The same handler serves
// the UI isolate and the headless engine created for a cold background launch.
@pragma('vm:entry-point')
void iosBackgroundRefresh() {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(initIOSBackgroundRefresh());
}

Future<bool>? _refreshing;

Future<bool> _runIOSRefresh() async {
  try {
    return await (_refreshing ??= _refreshWidgets()
        .then((_) => true)
        .whenComplete(() => _refreshing = null));
  } catch (_) {
    return false;
  }
}

Future<void> initIOSBackgroundRefresh() async {
  backgroundChannel.setMethodCallHandler((call) async {
    switch (call.method) {
      case 'resume':
        // app.dart already refreshes weather and the daily schedule on resume.
        return true;
      case 'refresh':
        if (call.arguments == false) return true;
        return _runIOSRefresh();
      default:
        throw MissingPluginException();
    }
  });
  try {
    await backgroundChannel.invokeMethod<bool>('ready');
  } on MissingPluginException {
    // A missing native channel must not block startup.
  } on PlatformException {
    // The host may be unable to schedule a refresh.
  }
}

// Only the old one-off Android jobs used these IDs. Never cancel the periodic
// refresh or pass the stored order number to WorkManager.
Future<void> clearLegacyPickupChecks({
  Future<void> Function(String name)? cancel,
}) async {
  const prefix = 'pickup_watch_v1';
  try {
    final prefs = await SharedPreferences.getInstance();
    for (final key in prefs.getKeys()) {
      if (key != prefix && !key.startsWith('$prefix.')) continue;
      final entries = prefs.get(key);
      var retry = false;
      if (cancel != null && entries is List) {
        for (final entry in entries.whereType<String>()) {
          try {
            if (jsonDecode(entry) case {'id': String id, 'due': int due}) {
              if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(id)) continue;
              await cancel('newclass.pickup.$id.$due');
            }
          } on FormatException {
            // Skip damaged records without logging private order data.
          } catch (_) {
            retry = true;
          }
        }
      }
      if (!retry) await prefs.remove(key);
    }
  } catch (_) {
    // Cleanup must not block periodic refresh. Late callbacks are ignored.
  }
}

Future<void> initBackgroundRefresh() async {
  if (Platform.isIOS) {
    await initIOSBackgroundRefresh();
    return clearLegacyPickupChecks();
  }
  if (!Platform.isAndroid) return;
  await Workmanager().initialize(backgroundCallbackDispatcher);
  await clearLegacyPickupChecks(cancel: Workmanager().cancelByUniqueName);
  await Workmanager().registerPeriodicTask(
    _backgroundTaskUniqueName,
    _backgroundTaskName,
    frequency: const Duration(hours: 3),
    constraints: Constraints(networkType: NetworkType.connected),
    existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
  );
}
