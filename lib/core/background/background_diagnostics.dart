import 'dart:convert';

import 'package:campus_bridge/campus_bridge.dart';
import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../storage/settings_store.dart';

// Persist only fixed outcome codes and times. Never store exception text,
// credentials or server responses in this log.
enum RefreshOutcome {
  started,
  success,
  notDue,
  nightPause,
  unconfigured,
  noSession,
  expired,
  network,
  service,
  superseded,
  localFailure,
}

DateTime? _time(Object? value) {
  if (value is! int || value <= 0 || value > 8640000000000000) return null;
  return DateTime.fromMillisecondsSinceEpoch(value);
}

Map<String, dynamic> _json(SharedPreferences prefs, String key) {
  try {
    final value = jsonDecode(prefs.getString(key) ?? '');
    if (value is Map<String, dynamic>) return value;
  } catch (_) {
    // A damaged record is not evidence that a query took place.
  }
  return const {};
}

DateTime? _fetchedAt(SharedPreferences prefs, String key) {
  // The model deserializers substitute now for invalid timestamps. Diagnostics
  // must never turn a missing date into a successful query just now.
  final value = _json(prefs, key)['fetchedAt'];
  final at = value is String ? DateTime.tryParse(value)?.toLocal() : null;
  return at != null && at.millisecondsSinceEpoch > 0 ? at : null;
}

class RefreshRecord {
  const RefreshRecord({
    this.checked,
    this.attempt,
    this.success,
    this.outcome,
    this.attemptOutcome,
  });

  final RefreshOutcome? attemptOutcome;

  final DateTime? checked;
  final DateTime? attempt;
  final DateTime? success;
  final RefreshOutcome? outcome;

  static RefreshRecord _read(
    SharedPreferences prefs,
    String key,
    String scope,
  ) {
    final data = _json(prefs, key);
    if (data['scope'] != scope) return const RefreshRecord();
    return RefreshRecord(
      checked: _time(data['checked']),
      attempt: _time(data['attempt']),
      success: _time(data['success']),
      outcome: RefreshOutcome.values
          .where((e) => e.name == data['outcome'])
          .firstOrNull,
      attemptOutcome: RefreshOutcome.values
          .where((e) => e.name == data['attemptOutcome'])
          .firstOrNull,
    );
  }
}

const _schedule = 'diagnostics.schedule.v1';
const _revision = 'settings.identity_revision';

/// A read-only snapshot. Foreground and background fetches both update the
/// authoritative caches, while only a worker may update the record.
class RefreshDiagnostics {
  const RefreshDiagnostics({required this.schedule, this.syncedAt});

  final RefreshRecord schedule;
  final DateTime? syncedAt;

  static Future<RefreshDiagnostics> read({
    CredentialStore? credentials,
  }) => withCacheLock(() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final revision = prefs.getInt(_revision) ?? 0;
    // Verify owner-bound snapshots even if an account switch was interrupted.
    // Legacy 1.4 snapshots have no owner. Never read the password or cookies.
    final snapshot = _json(prefs, SettingsStore.scheduleKey);
    var ownerMatches = snapshot['owner'] == null;
    if (!ownerMatches) {
      try {
        final account =
            (await (credentials ?? SecureCredentialStore()).readAccount())
                ?.trim();
        ownerMatches =
            account != null &&
            account.isNotEmpty &&
            snapshot['owner'] ==
                sha256.convert(utf8.encode(account)).toString();
      } catch (_) {
        // Hide unverified timestamps if secure storage is unavailable.
      }
    }
    return RefreshDiagnostics(
      schedule: ownerMatches
          ? RefreshRecord._read(prefs, _schedule, '$revision')
          : const RefreshRecord(),
      syncedAt: !ownerMatches || SettingsStore.readSchedule(prefs) == null
          ? null
          : _fetchedAt(prefs, SettingsStore.scheduleKey),
    );
  });
}

/// A worker can finish after a different account or newer task won the
/// race. Check the persisted identity under the same lock as SettingsStore.
class RefreshJournal {
  RefreshJournal(this.store, this.started) : _revisionAtStart = store.revision;

  final SettingsStore store;
  final DateTime started;
  final int _revisionAtStart;

  // Keep failed background attempts on the daily cadence without delaying a
  // foreground login that can renew an expired session.
  Future<bool> beginSchedule(DateTime now) => withCacheLock(() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    if ((prefs.getInt(_revision) ?? 0) != _revisionAtStart) return false;
    final previous = RefreshRecord._read(prefs, _schedule, '$_revisionAtStart');
    if (!SettingsStore.scheduleAutoSyncDue(
          now: now,
          fetchedAt: SettingsStore.readSchedule(
            prefs,
            owner: sha256.convert(utf8.encode(store.account)).toString(),
          )?.fetchedAt,
          lastAttempt: store.scheduleAutoSyncAttempt,
        ) ||
        (previous.attemptOutcome != RefreshOutcome.nightPause &&
            previous.attempt != null &&
            now.difference(previous.attempt!) <
                SettingsStore.scheduleAutoSyncInterval)) {
      return false;
    }
    await _save(
      prefs,
      _schedule,
      '$_revisionAtStart',
      previous,
      RefreshOutcome.started,
      now,
      null,
    );
    return true;
  });

  Future<void> _save(
    SharedPreferences prefs,
    String key,
    String scope,
    RefreshRecord previous,
    RefreshOutcome outcome,
    DateTime? attemptedAt,
    DateTime? succeededAt,
  ) async {
    await prefs.setString(
      key,
      jsonEncode({
        'scope': scope,
        'checked': started.millisecondsSinceEpoch,
        'attempt': (attemptedAt ?? previous.attempt)?.millisecondsSinceEpoch,
        'success': (succeededAt ?? previous.success)?.millisecondsSinceEpoch,
        'outcome': outcome.name,
        'attemptOutcome':
            (attemptedAt == null ? previous.attemptOutcome : outcome)?.name,
      }),
    );
  }

  Future<void> record({
    required RefreshOutcome outcome,
    DateTime? attemptedAt,
    DateTime? succeededAt,
    Future<void> Function()? onCurrentFailure,
  }) async {
    try {
      await withCacheLock(() async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.reload();
        if ((prefs.getInt(_revision) ?? 0) != _revisionAtStart) return;
        const key = _schedule;
        final previous = RefreshRecord._read(prefs, key, '$_revisionAtStart');
        final run = started.millisecondsSinceEpoch;
        if ((previous.checked?.millisecondsSinceEpoch ?? 0) > run) {
          // A one-off refresh can skip the daily sync while a periodic sync
          // is still in flight. Finish that attempt without replacing the
          // newer check or a newer network request.
          if (attemptedAt != null &&
              previous.attemptOutcome == RefreshOutcome.started &&
              previous.attempt?.millisecondsSinceEpoch ==
                  attemptedAt.millisecondsSinceEpoch) {
            final data = _json(prefs, key);
            data['attemptOutcome'] = outcome.name;
            if (succeededAt != null) {
              data['success'] = succeededAt.millisecondsSinceEpoch;
            }
            await prefs.setString(key, jsonEncode(data));
          }
          return;
        }
        await _save(
          prefs,
          key,
          '$_revisionAtStart',
          previous,
          outcome,
          attemptedAt,
          succeededAt,
        );
        await onCurrentFailure?.call();
      });
    } catch (_) {
      // Diagnostics are best effort and must not prevent a refresh.
    }
  }
}
