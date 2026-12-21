import 'dart:convert';
import 'dart:math' show Random;

import 'package:campus_bridge/campus_bridge.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/electricity_balance.dart';
import '../models/electricity_history.dart';
import '../models/room_ref.dart';
import '../schedule/schedule_archive.dart';
import '../schedule/schedule_changes.dart';
import '../schedule/schedule_conflicts.dart';
import '../schedule/schedule_edits.dart';
import '../schedule/schedule_preferences.dart';
import '../schedule/sync_window.dart';
import '../widgets/widget_data.dart';
import '../models/schedule_data.dart';

abstract class CredentialStore {
  Future<String?> readAccount();
  Future<String?> readPassword();
  Future<void> saveAccount(String value);
  Future<void> savePassword(String value);
  Future<String?> readScheduleCookies();
  Future<void> saveScheduleCookies(String value);
  Future<void> clearScheduleCookies();
  Future<void> clear();
}

class SecureCredentialStore implements CredentialStore {
  SecureCredentialStore({FlutterSecureStorage? storage})
    : _storage =
          storage ??
          const FlutterSecureStorage(
            iOptions: IOSOptions(
              accessibility: KeychainAccessibility.unlocked_this_device,
              synchronizable: false,
            ),
          );

  static const _accountKey = 'academic_account';
  static const _passwordKey = 'academic_password';
  static const _cookiesKey = 'jwgl_cookies';

  final FlutterSecureStorage _storage;

  @override
  Future<String?> readAccount() => _storage.read(key: _accountKey);

  @override
  Future<String?> readPassword() => _storage.read(key: _passwordKey);

  @override
  Future<void> saveAccount(String value) =>
      _storage.write(key: _accountKey, value: value);

  @override
  Future<void> savePassword(String value) =>
      _storage.write(key: _passwordKey, value: value);

  @override
  Future<String?> readScheduleCookies() => _storage.read(key: _cookiesKey);

  @override
  Future<void> saveScheduleCookies(String value) =>
      _storage.write(key: _cookiesKey, value: value);

  @override
  Future<void> clearScheduleCookies() => _storage.delete(key: _cookiesKey);

  @override
  Future<void> clear() async {
    await _storage.delete(key: _accountKey);
    await _storage.delete(key: _passwordKey);
    await _storage.delete(key: _cookiesKey);
  }
}

class RefreshLease {
  const RefreshLease._(this.key, this.token, this.revision);
  final String key;
  final String token;
  final int revision;
}

/// A confirmation applies only to the exact school snapshots that were shown.
class ScheduleReviewRequired implements Exception {
  ScheduleReviewRequired._(this.previous, this.incoming, this.revision)
    : _baseline = jsonEncode(previous.toJson()),
      _candidate = jsonEncode(incoming.toJson());

  final ScheduleData previous;
  final ScheduleData incoming;
  final int revision;
  final String _baseline;
  final String _candidate;

  static bool needed(ScheduleData previous, ScheduleData incoming) {
    if (previous.courses.isEmpty) return false;
    if (incoming.courses.isEmpty) return true;
    // The portal may truncate either entire rows or the weeks in each row.
    int lessons(ScheduleData data) => data.courses.fold(
      0,
      (count, c) => count + (c.weeks.isEmpty ? 20 : c.weeks.length),
    );
    return incoming.courses.length * 2 <= previous.courses.length ||
        lessons(incoming) * 2 <= lessons(previous);
  }
}

class SettingsStore extends ChangeNotifier {
  SettingsStore(this._prefs, this._credentials, {this.widgets});

  final WidgetPublisher? widgets;
  static const _historyKey = 'cache.power_history';
  static const _powerRequest = 'cache.power_request';
  static const _identityRevision = 'settings.identity_revision';
  int _revision = 0;
  int get revision => _revision;
  ElectricityHistory electricityHistory = const ElectricityHistory();
  ScheduleEdits edits = const ScheduleEdits();
  ScheduleData? originalSchedule;
  List<ScheduleChangeBatch> changeHistory = const [];

  static const roomNoKey = 'settings.room_no';
  static const dormAreaKey = 'settings.dorm_area';
  static const dormBuildingKey = 'settings.dorm_building';
  static const dormRoomKey = 'settings.dorm_room';
  static const dormAreaHexi = 'hexi';
  static const dormAreaRongyuan = 'rongyuan';
  static const roomRefKey = 'cache.room_ref';
  static const balanceKey = 'cache.balance';
  static const scheduleKey = 'cache.schedule';
  static const semesterStartKey = 'settings.semester_start';
  static const semesterStartForKey = 'settings.semester_start_for';
  static const semesterStartManualKey = 'settings.semester_start_manual';
  static const scheduleAutoSyncAttemptKey = 'cache.schedule_auto_sync_attempt';
  static const scheduleAutoSyncInterval = Duration(hours: 24);

  final SharedPreferences _prefs;
  final CredentialStore _credentials;

  String account = '';
  String password = '';
  String roomNo = '';

  /// 宿舍区：'hexi' 河西（协和校区）/ 'rongyuan' 榕苑（师大旗山校区）。
  /// 两片宿舍的水电与后勤走不同系统，电费页与校园页据此区分说明。
  String dormArea = dormAreaHexi;

  bool get isRongyuan => dormArea == dormAreaRongyuan;
  String dormBuilding = '';
  String dormRoom = '';
  RoomRef? resolvedRoom;
  ElectricityBalance? balance;
  ScheduleData? schedule;
  DateTime? semesterStart;

  bool get isConfigured =>
      account.trim().isNotEmpty && password.isNotEmpty && isValidRoomNo(roomNo);

  bool get hasValidRoom => isValidRoomNo(roomNo);

  bool get hasSchedule => schedule != null;

  bool get hasBalance => balance != null;

  int get maxWeek => schedule?.maxWeek ?? 20;

  DateTime get editingSemesterStart =>
      semesterStart ?? SemesterCalendar.defaultStart(_localTerm);

  int currentWeek(DateTime now) {
    final start = semesterStart;
    if (schedule == null || start == null) return 1;
    final week = SemesterCalendar.weekForDate(now, start);
    if (week < 1) return 1;
    if (week > maxWeek) return maxWeek;
    return week;
  }

  Future<T> _write<T>(Future<T> Function() action) => withCacheLock(() async {
    await _prefs.reload();
    return action();
  });

  static const _powerLease = 'refresh.power';
  static const _scheduleLease = 'refresh.schedule';
  static const _leaseLifetime = Duration(minutes: 5);

  // Claim under the native cross-engine lock. Neither HTTP nor a confirmation
  // dialog holds that lock. A dead engine's claim can be replaced after expiry.
  Future<RefreshLease?> claimRefresh({
    required bool schedule,
    required int expectedRevision,
    DateTime? dailyAt,
  }) {
    final number = roomNo;
    final room = ElectricityHistory.keyFor(resolvedRoom);
    return _write(() async {
      if (!_current || revision != expectedRevision) return null;
      if (!schedule &&
          (number != readRoomNo(_prefs) ||
              room != ElectricityHistory.keyFor(readCachedRoom(_prefs)))) {
        return null;
      }
      if (dailyAt != null &&
          !scheduleAutoSyncDue(
            now: dailyAt,
            fetchedAt: _readOriginal()?.fetchedAt,
            lastAttempt: scheduleAutoSyncAttempt,
          )) {
        return null;
      }
      final key = schedule ? _scheduleLease : _powerLease;
      final now = DateTime.now().millisecondsSinceEpoch;
      final old = _object(key);
      final start = old['start'];
      if (old['revision'] == revision && start is int &&
          start <= now && now - start < _leaseLifetime.inMilliseconds) {
        return null;
      }
      final token = jsonEncode({
        'revision': revision,
        'start': now,
        'id': Random.secure().nextInt(1 << 30),
      });
      if (!await _prefs.setString(key, token)) return null;
      return RefreshLease._(key, token, revision);
    });
  }

  bool _owns(RefreshLease lease) => _current &&
      revision == lease.revision && _prefs.get(lease.key) == lease.token;

  Future<bool> ownsRefresh(RefreshLease lease) => _write(() async => _owns(lease));

  Future<void> releaseRefresh(RefreshLease lease) => _write(() async {
    if (_prefs.get(lease.key) == lease.token) await _prefs.remove(lease.key);
  });

  Future<void> reportRefreshError(RefreshLease lease, WidgetPublisher publisher) =>
      _write(() async {
        if (_owns(lease)) {
          await publisher.setError(schedule: lease.key == _scheduleLease, failed: true);
        }
      });

  String get _accountHash => sha256.convert(utf8.encode(account)).toString();
  ScheduleData? _readOriginal() => readSchedule(_prefs, owner: _accountHash);

  String get _termHash {
    final semester = originalSchedule?.semester ?? _localTerm;
    return sha256.convert(utf8.encode('$account/$semester')).toString();
  }

  String get scheduleEditsKey => 'schedule.edits.$_termHash';
  String get scheduleChangesKey => 'schedule.changes.$_termHash';

  String get scheduleArchivesKey => 'schedule.archives.$_accountHash';
  String get schedulePreferencesKey => 'schedule.preferences.$_accountHash';
  SchedulePreferences schedulePreferences = const SchedulePreferences();
  List<ScheduleArchive> scheduleArchives = const [];
  final _undo = <ScheduleEdits>[];
  Object? _editsSource;
  Object? _archivesSource;
  Object? _scheduleSource;
  Object? _preferencesSource;

  bool get canUndoScheduleEdit => _undo.isNotEmpty;

  Map<String, dynamic> _object(String key) {
    final raw = _prefs.get(key);
    if (raw is String) {
      try {
        return jsonDecode(raw) as Map<String, dynamic>;
      } catch (_) {
        // A damaged profile cannot prevent loading the school's timetable.
      }
    }
    return {};
  }

  void _loadPreferences() {
    _preferencesSource = _prefs.get(schedulePreferencesKey);
    try {
      schedulePreferences = SchedulePreferences.fromJson(
        _object(schedulePreferencesKey),
      );
    } catch (_) {
      schedulePreferences = const SchedulePreferences();
    }
  }

  void _loadArchives() {
    final source = (
      scheduleArchivesKey,
      schedule?.semester,
      _prefs.get(scheduleArchivesKey),
    );
    if (_archivesSource == source) return;
    _archivesSource = source;
    final archives = <ScheduleArchive>[];
    if (account.isNotEmpty) {
      for (final e in _object(scheduleArchivesKey).entries) {
        if (e.key == schedule?.semester) continue;
        try {
          final item = ScheduleArchive.fromJson(
            e.value as Map<String, dynamic>,
          );
          if (item.semester == e.key) archives.add(item);
        } catch (_) {
          // Skip just the damaged term, preserving its siblings.
        }
      }
    }
    archives.sort((a, b) => b.semesterStart.compareTo(a.semesterStart));
    scheduleArchives = List.unmodifiable(archives);
  }

  // Re-read under the cache lock. A worker started before the user edited a
  // class must archive the last saved edit, not its in-memory copy.
  Future<void> _archiveCurrent() async {
    if (account.isEmpty || !_current) return;
    _reloadSchedule();
    final current = schedule;
    if (current == null || current.semester.isEmpty) return;
    final item = ScheduleArchive(
      original: originalSchedule ?? _emptyTerm(),
      semesterStart: semesterStart!,
      edits: edits,
      changes: changeHistory,
      preferences: schedulePreferences,
    );
    await _prefs.setString(
      scheduleArchivesKey,
      jsonEncode({
        ..._object(scheduleArchivesKey),
        item.semester: item.toJson(),
      }),
    );
  }

  void _loadChanges() {
    changeHistory = const [];
    if (originalSchedule == null || account.isEmpty) return;
    final items = _prefs.get(scheduleChangesKey);
    if (items is! List) return;
    final history = <ScheduleChangeBatch>[];
    for (final raw in items.take(ScheduleChangeBatch.historyLimit)) {
      try {
        final batch = ScheduleChangeBatch.fromJson(
          jsonDecode(raw as String) as Map<String, dynamic>,
        );
        if (batch.changes.isNotEmpty) history.add(batch);
      } catch (_) {
        // One damaged batch should not obscure the timetable or older changes.
      }
    }
    changeHistory = history;
  }

  String get _localTerm {
    final now = DateTime.now();
    final year = now.month >= 8 ? now.year : now.year - 1;
    return '$year-${year + 1}-${now.month >= 8 || now.month == 1 ? 1 : 2}';
  }

  ScheduleData _emptyTerm() => ScheduleData(
    semester: _localTerm,
    timeModeId: '',
    weekdays: ScheduleData.weekdayNames,
    slots: ScheduleSlot.fallback,
    courses: const [],
    notes: const [],
    fetchedAt: DateTime.fromMillisecondsSinceEpoch(0),
  );

  void _mergeSchedule({DateTime? startOverride}) {
    edits = const ScheduleEdits();
    _scheduleSource = (_accountHash, _prefs.get(scheduleKey), scheduleEditsKey);
    final raw = _editsSource = _prefs.get(scheduleEditsKey);
    if (raw is String) {
      try {
        edits = ScheduleEdits.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      } catch (_) {
        // A damaged local override must not hide the school timetable.
      }
    }
    final base = originalSchedule ?? (edits.isEmpty ? null : _emptyTerm());
    semesterStart = readSemesterStart(_prefs);
    final term = _prefs.getString(semesterStartForKey);
    final manual = _prefs.getBool(semesterStartManualKey) ?? false;
    if (base != null && (!manual || term != base.semester)) {
      // 非手动校准时开学日永远按校历推算，同步课表不重置周次，
      // 也自愈旧版误存的「同步当周为第一周」。
      semesterStart = SemesterCalendar.defaultStart(base.semester);
    }
    if (startOverride != null) semesterStart = startOverride;
    schedule = base == null ? null : _effectiveSchedule(base, edits);
  }

  void _loadElectricity() {
    resolvedRoom = readCachedRoom(_prefs);
    balance = readCachedBalance(_prefs);
    electricityHistory = const ElectricityHistory();
    final raw = _prefs.getString(_historyKey);
    if (raw != null) {
      try {
        final history = ElectricityHistory.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
        if (history.roomKey == ElectricityHistory.keyFor(resolvedRoom)) {
          electricityHistory = history;
        }
      } catch (_) {
        // Start a fresh series from the last valid balance.
      }
    }
    final cached = balance;
    if (cached != null &&
        ElectricityHistory.keyFor(cached.room) ==
            ElectricityHistory.keyFor(resolvedRoom)) {
      electricityHistory = electricityHistory.record(cached);
    }
  }

  Future<void> _publishSchedule() async {
    await widgets?.publishSchedule(
      schedule: schedule,
      semesterStart: semesterStart,
    );
  }

  ScheduleData _effectiveSchedule(ScheduleData base, ScheduleEdits value) =>
      schedulePreferences.apply(value.apply(base, semesterStart: semesterStart));

  ScheduleData previewEdits(ScheduleEdits value) =>
      _effectiveSchedule(originalSchedule ?? _emptyTerm(), value);

  List<String> conflictsFor(ScheduleEdits value) =>
      newScheduleConflicts(schedule, previewEdits(value));

  Future<void> saveEdits(ScheduleEdits value) => _saveEdits(value, undo: false);

  Future<void> undoScheduleEdit() async {
    if (_undo.isNotEmpty) await _saveEdits(_undo.last, undo: true);
  }

  Future<void> _saveEdits(ScheduleEdits value, {required bool undo}) {
    final key = scheduleEditsKey;
    final previous = edits;
    return _write(() async {
      final latest = _readOriginal();
      if (!_current ||
          key != scheduleEditsKey ||
          previous != edits ||
          _prefs.get(key) != _editsSource ||
          ((previous.adjustments.isNotEmpty || value.adjustments.isNotEmpty) &&
              semesterStart != readSemesterStart(_prefs)) ||
          _preferencesSource != _prefs.get(schedulePreferencesKey) ||
          latest?.semester != originalSchedule?.semester ||
          latest?.fetchedAt != originalSchedule?.fetchedAt ||
          (undo && (_undo.isEmpty || _undo.last != value))) {
        throw StateError('账号或课表已变化');
      }
      if (!undo && value.adjustments != previous.adjustments) {
        for (final rule in value.adjustments.values) {
          if (rule != previous.adjustments[rule.target] &&
              (schedule == null || !rule.inTerm(editingSemesterStart, maxWeek))) {
            throw ArgumentError('调休日期须在当前学期内');
          }
        }
      }
      if (value.isEmpty) {
        await _prefs.remove(key);
      } else {
        await _prefs.setString(key, jsonEncode(value.toJson()));
      }
      if (undo) {
        _undo.removeLast();
      } else {
        if (_undo.length >= 20) _undo.removeAt(0);
        _undo.add(previous);
      }
      _mergeSchedule();
      await _persistTerm();
      await _publishSchedule();
      notifyListeners();
    });
  }

  Future<void> saveSchedulePreferences(SchedulePreferences value) {
    final key = schedulePreferencesKey;
    final term = scheduleEditsKey;
    return _write(() async {
      if (!_current ||
          key != schedulePreferencesKey ||
          term != scheduleEditsKey ||
          _readOriginal()?.semester != originalSchedule?.semester) {
        throw StateError('账号或学期已变化');
      }
      await _prefs.setString(key, jsonEncode(value.toJson()));
      _reloadSchedule();
      await _publishSchedule();
      notifyListeners();
    });
  }

  void _reloadSchedule() {
    // Preserve object identity while an editor or detail sheet is open if an
    // unrelated cache refresh has not actually changed the timetable.
    final source = (_accountHash, _prefs.get(scheduleKey), scheduleEditsKey);
    if (_scheduleSource == source &&
        _editsSource == _prefs.get(scheduleEditsKey) &&
        _preferencesSource == _prefs.get(schedulePreferencesKey) &&
        semesterStart == readSemesterStart(_prefs) &&
        (schedule == null ||
            _prefs.get(semesterStartForKey) == schedule?.semester)) {
      _loadChanges();
      _loadArchives();
      return;
    }
    final latest = _readOriginal();
    final before = jsonEncode(edits.toJson());
    final old = originalSchedule;
    originalSchedule = latest;
    _loadPreferences();
    _loadChanges();
    _mergeSchedule();
    if (old?.semester != latest?.semester ||
        old?.fetchedAt != latest?.fetchedAt ||
        before != jsonEncode(edits.toJson())) {
      _undo.clear();
    }
    _loadArchives();
  }

  bool get _current => (_prefs.getInt(_identityRevision) ?? 0) == _revision;
  Future<void> _invalidateSession() async {
    _revision++;
    await _prefs.setInt(_identityRevision, _revision);
    await _credentials.clearScheduleCookies();
    await _prefs.remove(scheduleAutoSyncAttemptKey);
  }

  Future<void> load() => _write(() async {
    try {
      account = (await _credentials.readAccount())?.trim() ?? '';
      password = await _credentials.readPassword() ?? '';
    } catch (_) {
      account = '';
      password = '';
    }
    _revision = _prefs.getInt(_identityRevision) ?? 0;
    roomNo = readRoomNo(_prefs);
    dormArea = readDormArea(_prefs);
    dormBuilding = _prefs.getString(dormBuildingKey) ?? '';
    dormRoom = _prefs.getString(dormRoomKey) ?? '';
    _loadElectricity();
    _undo.clear();
    _reloadSchedule();
    if (schedule != null && readSemesterStart(_prefs) != semesterStart) {
      await _persistTerm();
    }
  });

  Future<void> reloadCaches({bool publish = false}) => _write(() async {
    if (!_current || roomNo != readRoomNo(_prefs)) return;
    _reloadSchedule();
    _loadElectricity();
    if (publish) {
      await _publishSchedule();
      await widgets?.publishElectricity(balance);
    }
    notifyListeners();
  });

  Future<void> _persistTerm() async {
    if (semesterStart == null) return;
    await _prefs.setString(semesterStartKey, semesterStart!.toIso8601String());
    await _prefs.setString(semesterStartForKey, schedule?.semester ?? '');
  }

  Future<bool> setResolvedRoom(
    RoomRef room, {
    RoomRef? expected,
    bool selected = true,
    RefreshLease? lease,
    int? expectedRevision,
  }) => _write(() async {
    if (!_current ||
        (expectedRevision != null && revision != expectedRevision) ||
        (lease != null && !_owns(lease)) ||
        room.roomNo != readRoomNo(_prefs)) {
      return false;
    }
    final old = ElectricityHistory.keyFor(readCachedRoom(_prefs));
    if (!selected &&
        old != ElectricityHistory.keyFor(expected) &&
        old != ElectricityHistory.keyFor(room)) {
      return false;
    }
    if (old != null && old != ElectricityHistory.keyFor(room)) {
      await _clearRoomCache(keepLease: lease != null);
    } else if (old != ElectricityHistory.keyFor(room) && lease == null) {
      await _prefs.remove(_powerLease);
    }
    resolvedRoom = room;
    await writeCachedRoom(_prefs, room);
    notifyListeners();
    return true;
  });

  Future<bool> setBalance(
    ElectricityBalance value, {
    DateTime? requestedAt,
    WidgetPublisher? publisher,
    RefreshLease? lease,
  }) => _write(() async {
    if (!_current || (lease != null && !_owns(lease))) return false;
    final room = value.room;
    final started = (requestedAt ?? value.fetchedAt).microsecondsSinceEpoch;
    final reading = double.tryParse(value.degree.trim());
    if (reading == null ||
        !reading.isFinite ||
        room == null ||
        room.roomNo != readRoomNo(_prefs) ||
        ElectricityHistory.keyFor(room) !=
            ElectricityHistory.keyFor(readCachedRoom(_prefs)) ||
        started < (_prefs.getInt(_powerRequest) ?? 0)) {
      return false;
    }
    _loadElectricity();
    if (balance != null && !value.fetchedAt.isAfter(balance!.fetchedAt)) {
      return false;
    }
    final history = electricityHistory.record(value);
    await writeCachedBalance(_prefs, value);
    balance = value;
    electricityHistory = history;
    await _prefs.setInt(_powerRequest, started);
    await _prefs.setString(_historyKey, jsonEncode(history.toJson()));
    final target = publisher ?? widgets;
    await target?.setError(schedule: false, failed: false);
    await target?.publishElectricity(value);
    notifyListeners();
    return true;
  });

  Future<void> saveSchedule(
    ScheduleData value, {
    int? expectedRevision,
    String? cookies,
    WidgetPublisher? publisher,
    RefreshLease? lease,
    ScheduleReviewRequired? confirmation,
  }) => _write(() async {
    if (!_current ||
        (lease != null && !_owns(lease)) ||
        (expectedRevision != null && expectedRevision != _revision)) {
      throw StateError('教务账号或同步请求已更改');
    }
    final latest = _readOriginal();
    if (confirmation != null &&
        (revision != confirmation.revision ||
            jsonEncode(latest?.toJson()) != confirmation._baseline ||
            jsonEncode(value.toJson()) != confirmation._candidate)) {
      throw StateError('课表已变化，请重新同步');
    }
    if (latest != null && latest.fetchedAt.isAfter(value.fetchedAt)) return;
    if (confirmation == null && latest != null &&
        ScheduleReviewRequired.needed(latest, value)) {
      throw ScheduleReviewRequired._(latest, value, revision);
    }
    final changes = scheduleChanges(account.isEmpty ? null : latest, value);
    if (cookies != null) {
      await _credentials.saveScheduleCookies(cookies);
      if (passwordRejected) await _prefs.remove(_rejectedRevision);
    }
    final switching = latest?.semester != value.semester;
    if (switching && (latest != null || _localTerm != value.semester)) {
      await _archiveCurrent();
    }
    _loadPreferences();
    final returning = switching
        ? scheduleArchives
              .where((a) => a.semester == value.semester)
              .firstOrNull
        : null;
    await writeSchedule(_prefs, value, owner: _accountHash);
    _undo.clear();
    originalSchedule = value;
    if (returning != null) {
      await _prefs.setString(
        semesterStartKey,
        returning.semesterStart.toIso8601String(),
      );
      await _prefs.setString(semesterStartForKey, value.semester);
      if (returning.edits.isEmpty) {
        await _prefs.remove(scheduleEditsKey);
      } else {
        await _prefs.setString(
          scheduleEditsKey,
          jsonEncode(returning.edits.toJson()),
        );
      }
      if (returning.changes.isEmpty) {
        await _prefs.remove(scheduleChangesKey);
      } else {
        await _prefs.setStringList(scheduleChangesKey, [
          for (final batch in returning.changes) jsonEncode(batch.toJson()),
        ]);
      }
      final archives = _object(scheduleArchivesKey)..remove(value.semester);
      await _prefs.setString(scheduleArchivesKey, jsonEncode(archives));
    }
    _loadChanges();
    if (changes.isNotEmpty) {
      changeHistory = [
        ScheduleChangeBatch(value.fetchedAt, changes),
        ...changeHistory.take(ScheduleChangeBatch.historyLimit - 1),
      ];
      await _prefs.setStringList(
        scheduleChangesKey,
        changeHistory.map((batch) => jsonEncode(batch.toJson())).toList(),
      );
    }
    _mergeSchedule();
    if (switching) _loadArchives();
    await _persistTerm();
    final target = publisher ?? widgets;
    await target?.setError(schedule: true, failed: false);
    await target?.publishSchedule(
      schedule: schedule,
      semesterStart: semesterStart,
    );
    notifyListeners();
  });

  Future<void> setSemesterStart(DateTime date) => _write(() async {
    await _prefs.setBool(semesterStartManualKey, true);
    originalSchedule = _readOriginal();
    _mergeSchedule(startOverride: SemesterCalendar.mondayOf(date));
    await _persistTerm();
    await _publishSchedule();
    notifyListeners();
  });

  /// 官网校历开学日：非手动校准时优先采用，手动值不被覆盖。
  Future<void> applyOfficialTermStart(DateTime date) => _write(() async {
    if (_prefs.getBool(semesterStartManualKey) ?? false) return;
    final monday = SemesterCalendar.mondayOf(date);
    if (semesterStart == monday) return;
    originalSchedule = _readOriginal();
    _mergeSchedule(startOverride: monday);
    await _persistTerm();
    await _publishSchedule();
    notifyListeners();
  });

  Future<void> saveSetup({
    required String account,
    required String password,
    required String roomNo,
  }) => _write(() async {
    final trimmedAccount = account.trim();
    final trimmedRoom = roomNo.trim();
    if (!_current) throw StateError('教务账号已更改');
    final switched = this.account != trimmedAccount;
    if (switched) await _archiveCurrent();
    if (switched || this.password != password) await _invalidateSession();
    if (switched) {
      // The secure store writes separate keys. An interrupted switch must
      // never leave one account paired with the other account's password.
      await _credentials.savePassword('');
      try {
        await _credentials.saveAccount(trimmedAccount);
        if (password.isNotEmpty) await _credentials.savePassword(password);
      } catch (_) {
        await _credentials.savePassword('');
        await _credentials.saveAccount(this.account);
        await _credentials.savePassword(this.password);
        notifyListeners();
        rethrow;
      }
      if (this.account.isNotEmpty ||
          schedule != null ||
          _prefs.containsKey(scheduleKey)) {
        await _clearScheduleCache();
      }
    } else {
      await _credentials.savePassword(password);
    }
    this.account = trimmedAccount;
    if (switched) {
      _loadPreferences();
      _loadArchives();
    }
    this.password = password;
    if (this.roomNo != trimmedRoom) {
      await _clearRoomCache();
      this.roomNo = trimmedRoom;
    }
    await _prefs.setString(roomNoKey, this.roomNo);
    notifyListeners();
  });

  // An account-only change leaves setup incomplete until a password is set.
  Future<void> updateAccount(String value, {String password = ''}) async {
    final trimmed = value.trim();
    if (trimmed.isEmpty || trimmed == account) return;
    await saveSetup(account: trimmed, password: password, roomNo: roomNo);
  }

  Future<void> updatePassword(String value) {
    final owner = revision;
    return _write(() async {
      if (!_current || owner != revision) throw StateError('教务账号已更改');
      if (value.isEmpty || value == password) return;
      await _invalidateSession();
      await _credentials.savePassword(value);
      password = value;
      notifyListeners();
    });
  }

  Future<void> updateRoomNo(String value) => _write(() async {
    final trimmed = value.trim();
    if (!isValidRoomNo(trimmed) || trimmed == roomNo) return;
    await _clearRoomCache();
    roomNo = trimmed;
    await _prefs.setString(roomNoKey, roomNo);
    notifyListeners();
  });

  Future<void> setDormArea(String value) => _write(() async {
    if (value != dormAreaHexi && value != dormAreaRongyuan) return;
    if (value == dormArea) return;
    dormArea = value;
    dormBuilding = '';
    await _prefs.setString(dormAreaKey, dormArea);
    await _prefs.remove(dormBuildingKey);
    notifyListeners();
  });

  Future<void> setDormBuilding(String value) => _write(() async {
    final trimmed = value.trim();
    if (trimmed == dormBuilding) return;
    dormBuilding = trimmed;
    if (trimmed.isEmpty) {
      await _prefs.remove(dormBuildingKey);
    } else {
      await _prefs.setString(dormBuildingKey, trimmed);
    }
    notifyListeners();
  });

  Future<void> setDormRoom(String value) => _write(() async {
    final trimmed = value.trim();
    if (trimmed == dormRoom) return;
    dormRoom = trimmed;
    if (trimmed.isEmpty) {
      await _prefs.remove(dormRoomKey);
    } else {
      await _prefs.setString(dormRoomKey, trimmed);
    }
    notifyListeners();
  });

  DateTime? get scheduleAutoSyncAttempt =>
      DateTime.tryParse(_prefs.getString(scheduleAutoSyncAttemptKey) ?? '');

  Future<bool> markScheduleAutoSyncAttempt(DateTime value, {RefreshLease? lease}) =>
      _write(() async {
        if (!_current || (lease != null && !_owns(lease))) return false;
        return _prefs.setString(scheduleAutoSyncAttemptKey, value.toIso8601String());
      });

  static const _rejectedRevision = 'refresh.rejected_revision';
  bool get passwordRejected => _prefs.get(_rejectedRevision) == revision;

  Future<void> markPasswordRejected(RefreshLease lease) => _write(() async {
    if (_owns(lease)) await _prefs.setInt(_rejectedRevision, revision);
  });

  Future<void> releasePausedAttempt(DateTime started, int revision) =>
      _write(() async {
        if (_current &&
            revision == _revision &&
            scheduleAutoSyncAttempt?.isAtSameMomentAs(started) == true) {
          await _prefs.remove(scheduleAutoSyncAttemptKey);
        }
      });

  static bool scheduleAutoSyncDue({
    required DateTime now,
    required DateTime? fetchedAt,
    required DateTime? lastAttempt,
  }) {
    if (ScheduleWindow.paused(now)) return false;
    if (fetchedAt != null &&
        now.difference(fetchedAt) < scheduleAutoSyncInterval) {
      return false;
    }
    // A 1.4 installation may have recorded a failed maintenance-time login.
    if (lastAttempt != null &&
        !ScheduleWindow.paused(lastAttempt) &&
        now.difference(lastAttempt) < scheduleAutoSyncInterval) {
      return false;
    }
    return true;
  }

  Future<String?> readScheduleCookies() {
    final owner = revision;
    return _write(() async {
      if (!_current || owner != revision) return null;
      return _credentials.readScheduleCookies();
    });
  }

  Future<void> saveScheduleCookies(String value) {
    final owner = revision;
    return _write(() async {
      if (!_current || owner != revision) throw StateError('教务账号已更改');
      await _credentials.saveScheduleCookies(value);
    });
  }

  Future<void> _clearRoomCache({bool keepLease = false}) async {
    if (!keepLease) await _prefs.remove(_powerLease);
    resolvedRoom = null;
    balance = null;
    electricityHistory = const ElectricityHistory();
    await _prefs.remove(_historyKey);
    await _prefs.remove(_powerRequest);
    await widgets?.setError(schedule: false, failed: false);
    await widgets?.publishElectricity(null);
    await _prefs.remove(roomRefKey);
    await _prefs.remove(balanceKey);
  }

  Future<void> _clearScheduleCache() async {
    _undo.clear();
    _editsSource = _scheduleSource = _archivesSource = null;
    scheduleArchives = const [];
    originalSchedule = null;
    changeHistory = const [];
    edits = const ScheduleEdits();
    schedule = null;
    semesterStart = null;
    await _prefs.remove(semesterStartKey);
    await _prefs.remove(semesterStartForKey);
    await _prefs.remove(semesterStartManualKey);
    await widgets?.setError(schedule: true, failed: false);
    await _publishSchedule();
    await _prefs.remove(scheduleKey);
    await _prefs.remove(scheduleAutoSyncAttemptKey);
  }

  static bool isValidRoomNo(String value) =>
      RegExp(r'^\d{3,6}$').hasMatch(value.trim());

  static RoomRef? readCachedRoom(SharedPreferences prefs) {
    final raw = prefs.getString(roomRefKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw);
      if (json is Map) {
        return RoomRef.fromJson(Map<String, dynamic>.from(json));
      }
    } catch (_) {}
    return null;
  }

  static Future<void> writeCachedRoom(
    SharedPreferences prefs,
    RoomRef? room,
  ) async {
    if (room == null) {
      await prefs.remove(roomRefKey);
    } else {
      await prefs.setString(roomRefKey, jsonEncode(room.toJson()));
    }
  }

  static ElectricityBalance? readCachedBalance(SharedPreferences prefs) {
    final raw = prefs.getString(balanceKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw);
      if (json is Map) {
        return ElectricityBalance.fromJson(Map<String, dynamic>.from(json));
      }
    } catch (_) {}
    return null;
  }

  static Future<void> writeCachedBalance(
    SharedPreferences prefs,
    ElectricityBalance? value,
  ) async {
    if (value == null) {
      await prefs.remove(balanceKey);
    } else {
      await prefs.setString(balanceKey, jsonEncode(value.toJson()));
    }
  }

  static ScheduleData? readSchedule(SharedPreferences prefs, {String? owner}) {
    final raw = prefs.getString(scheduleKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw);
      if (json is Map) {
        // Existing 1.4 caches have no owner. New snapshots bind the owner
        // and data in one write, also covering an interrupted account switch.
        if (owner != null && json['owner'] != null && json['owner'] != owner) {
          return null;
        }
        return ScheduleData.fromJson(Map<String, dynamic>.from(json));
      }
    } catch (_) {}
    return null;
  }

  static Future<void> writeSchedule(
    SharedPreferences prefs,
    ScheduleData value, {
    String? owner,
  }) async {
    await prefs.setString(
      scheduleKey,
      jsonEncode({...value.toJson(), 'owner': ?owner}),
    );
  }

  static String readRoomNo(SharedPreferences prefs) =>
      prefs.getString(roomNoKey) ?? '';

  static String readDormArea(SharedPreferences prefs) =>
      prefs.getString(dormAreaKey) == dormAreaRongyuan
      ? dormAreaRongyuan
      : dormAreaHexi;

  static DateTime? readSemesterStart(SharedPreferences prefs) =>
      DateTime.tryParse(prefs.getString(semesterStartKey) ?? '');
}
