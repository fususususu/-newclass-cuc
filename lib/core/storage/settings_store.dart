import 'dart:async' show TimeoutException;
import 'dart:isolate' show Isolate;
import 'dart:convert';
import 'dart:math' show Random;

import 'package:campus_bridge/campus_bridge.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../schedule/schedule_archive.dart';
import '../schedule/semester_form.dart';
import '../schedule/schedule_changes.dart';
import '../schedule/schedule_conflicts.dart';
import '../schedule/schedule_edits.dart';
import '../schedule/schedule_preferences.dart';
import '../schedule/sync_window.dart';
import '../student/student_profile.dart';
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
  ScheduleReviewRequired._(this.previous, this.incoming, this.revision);

  final ScheduleData previous;
  final ScheduleData incoming;
  final int revision;

  // 懒编码：抛错当下在保存锁内、主线程，整表 jsonEncode 两遍
  // 是同步尾段的卡顿点之一；真要校验时才算。
  late final String _baseline = jsonEncode(previous.toJson());
  late final String _candidate = jsonEncode(incoming.toJson());

  static bool needed(ScheduleData previous, ScheduleData incoming) {
    if (previous.courses.isEmpty) return false;
    if (incoming.courses.isEmpty) return true;
    if (validSemester(previous.semester) && validSemester(incoming.semester) &&
        previous.semester!=incoming.semester) {
      // Different semesters are not comparable by number of lessons.
      return incoming.semester.compareTo(previous.semester)<0 ||
          SemesterCalendar.defaultStart(incoming.semester).isAfter(DateTime.now());
    }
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
  static const _identityRevision = 'settings.identity_revision';
  int _revision = 0;
  int get revision => _revision;
  ScheduleEdits edits = const ScheduleEdits();
  ScheduleData? originalSchedule;
  List<ScheduleChangeBatch> changeHistory = const [];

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

  String get studentOwner => account.isEmpty ? '' : _accountHash;
  String get _profileKey => 'student.v1.$studentOwner';
  StudentProfile? _profile;
  StudentProfile? get student => isConfigured ? _profile : null;
  bool get promptForStudent =>
      isConfigured &&
      student == null &&
      !(_prefs.getBool('$_profileKey.skipped') ?? false);

  Future<void> saveStudent(
    StudentProfile? value, {
    required int ownerRevision,
  }) async {
    await _write(() async {
      if (!isConfigured || !_current || ownerRevision != revision) {
        throw StateError('教务账号已更改');
      }
      // 暂时跳过只隐藏补全提示，不删除已保存的画像。
      final ok = value == null
          ? await _prefs.setBool('$_profileKey.skipped', true)
          : await _prefs.setString(_profileKey, jsonEncode(value.toJson()));
      if (!ok) throw StateError('个人信息保存失败');
      if (value != null) _profile = value;
    });
    notifyListeners();
  }

  ScheduleData? schedule;
  DateTime? semesterStart;

  bool get isConfigured => account.trim().isNotEmpty && password.isNotEmpty;

  bool get hasSchedule => schedule != null;

  bool get cloudLoginVerified => isConfigured && _current && !passwordRejected &&
      _prefs.getInt('sync2.verified.$studentOwner') == revision;
  Future<void> confirmCloudLogin(int expected) async {
    if (expected!=revision || !_current || !isConfigured || schedule==null) return;
    await _prefs.setInt('sync2.verified.$studentOwner',expected);
    if(expected==revision)notifyListeners();
  }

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

  /// 全局锁内默认不 reload：prefs.reload() 整表回传在每次小写入
  /// （租约/标记/保存）都付一遍，是同步与操作卡顿的主因之一。
  /// 只有真正需要跨引擎新鲜度的读改写（租约 claim/校验、load、
  /// reloadCaches、saveSchedule、编辑冲突校验）才传 [reload]。
  Future<T> _write<T>(
    Future<T> Function() action, {
    Duration? waitTimeout,
    bool reload = false,
    Duration reloadTimeout = const Duration(seconds: 2),
  }) => withCacheLock(() async {
    if (reload) {
      // reload 挂起不能堵住写入本身：超时用现有缓存继续。
      try {
        await _prefs.reload().timeout(reloadTimeout);
      } on TimeoutException {
        // 用现有缓存继续写入。
      }
    }
    return action();
  }, waitTimeout: waitTimeout);

  /// 非关键后置写入（备份/安全存储/小组件发布）：有界且失败
  /// 不影响主课表保存，绝不让同步尾段挂死报「保存课表超时」。
  static Future<void> _bounded(Future<Object?> task, int seconds) async {
    try {
      await task.timeout(Duration(seconds: seconds));
    } catch (_) {}
  }

  /// 保存超时后校验：主缓存已写入本次课表就算成功。
  bool hasSavedSchedule(ScheduleData value) {
    if (identical(originalSchedule, value)) return true;
    final cached = _readOriginal();
    return cached != null &&
        cached.semester == value.semester &&
        cached.fetchedAt.isAtSameMomentAs(value.fetchedAt) &&
        cached.courses.length == value.courses.length;
  }

  static const _scheduleLease = 'refresh.schedule';
  static const _leaseLifetime = Duration(minutes: 5);

  // Claim under the native cross-engine lock. Neither HTTP nor a confirmation
  // dialog holds that lock. A dead engine's claim can be replaced after expiry.
  Future<RefreshLease?> claimRefresh({
    required int expectedRevision,
    DateTime? dailyAt,
    bool force = false,
  }) {
    // 租约 claim 不得在锁上久等：手动 force 2 秒、后台 5 秒，
    // 超时跳过锁直接写（本地队列/跨引擎锁都可抢占）。
    return _write(
      reload: true,
      reloadTimeout: const Duration(seconds: 1),
      waitTimeout: Duration(seconds: force ? 2 : 5),
      () async {
        if (!_current || revision != expectedRevision) return null;
        if (dailyAt != null &&
            !scheduleAutoSyncDue(
              now: dailyAt,
              fetchedAt: _readOriginal()?.fetchedAt,
              lastAttempt: scheduleAutoSyncAttempt,
            )) {
          return null;
        }
        final now = DateTime.now().millisecondsSinceEpoch;
        final old = _object(_scheduleLease);
        final start = old['start'];
        // 手动同步 force 抢占：后台每日同步被取消后仍可能占着租约
        // 跑残余流程（验证码竞速等），僵尸租约最长堵 5 分钟，
        // 不能让用户点同步只得到「课表正在同步」。被抢占方后续
        // _owns 检查失败会自行放弃，release 也只删自己的 token。
        if (!force &&
            old['revision'] == revision &&
            start is int &&
            start <= now &&
            now - start < _leaseLifetime.inMilliseconds) {
          return null;
        }
        final token = jsonEncode({
          'revision': revision,
          'start': now,
          'id': Random.secure().nextInt(1 << 30),
        });
        // setString 无界等待曾是 claim 最后一块无界段：平台通道
        // 挂起时手动同步在开始阶段耗尽外层超时。超时仍发租约，
        // 写入迟到落地 token 一致；真没落地时后续 owns 校验会
        // 明确报错，而不是开始阶段假死。
        try {
          await _prefs
              .setString(_scheduleLease, token)
              .timeout(const Duration(seconds: 2));
        } on TimeoutException {
          // 继续发租约，见上。
        }
        return RefreshLease._(_scheduleLease, token, revision);
      },
    );
  }

  bool _owns(RefreshLease lease) =>
      _current &&
      revision == lease.revision &&
      _prefs.get(lease.key) == lease.token;

  Future<bool> ownsRefresh(RefreshLease lease) => _write(
    reload: true,
    waitTimeout: const Duration(seconds: 2),
    () async => _owns(lease),
  );

  Future<void> releaseRefresh(RefreshLease lease) =>
      _write(reload: true, waitTimeout: const Duration(seconds: 2), () async {
        if (_prefs.get(lease.key) == lease.token) {
          await _prefs.remove(lease.key);
        }
      });

  Future<void> reportRefreshError(
    RefreshLease lease,
    WidgetPublisher publisher,
  ) async {
    // 锁内只校验租约归属，小组件发布移出锁。
    final owns = await _write(reload: true, () async => _owns(lease));
    if (owns) await publisher.setError(true);
  }

  String? _hashInput;
  String _hashValue = '';
  String get _accountHash {
    if (_hashInput != account) {
      _hashInput = account;
      _hashValue = sha256.convert(utf8.encode(account)).toString();
    }
    return _hashValue;
  }

  static const scheduleBackupKey = 'cache.schedule.backup';

  ScheduleData? _readOriginal() {
    final main = readSchedule(_prefs, owner: _accountHash);
    if (main != null) return main;
    // 主缓存缺失/损坏时用上一份成功课表兜底：失败同步绝不能
    // 把已有课表变没（首页「尚未同步课表」）。owner 校验防串账号。
    final raw = _prefs.getString(scheduleBackupKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw);
      if (json is Map && json['owner'] == _accountHash) {
        return ScheduleData.fromJson(Map<String, dynamic>.from(json));
      }
    } catch (_) {}
    return null;
  }

  String? _termHashInput;
  String _termHashValue = '';
  String get _termHash {
    final input = '$account/${originalSchedule?.semester ?? _localTerm}';
    if (_termHashInput != input) {
      _termHashInput = input;
      _termHashValue = sha256.convert(utf8.encode(input)).toString();
    }
    return _termHashValue;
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
    final source = (schedulePreferencesKey, _prefs.get(schedulePreferencesKey));
    // 源未变时保留同一对象：select 订阅者不重建，也省一次 JSON 解码。
    if (_preferencesSource == source) return;
    _preferencesSource = source;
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
  Future<ScheduleArchive> cacheSemesterPreview(ScheduleData data, int expectedRevision) async {
    if (!validSemester(data.semester)||data.courses.isEmpty)throw const FormatException('该学期暂无可用课表');
    late ScheduleArchive result;
    await _write(reload:true,() async {
      if(!_current||revision!=expectedRevision||account.isEmpty)throw StateError('账号已变化');
      _reloadSchedule();
      if(data.semester==originalSchedule?.semester)throw StateError('当前学期已切换');
      final old=scheduleArchives.where((a)=>a.semester==data.semester).firstOrNull;
      if(old!=null&&(old.original.fetchedAt.isAfter(data.fetchedAt)||ScheduleReviewRequired.needed(old.original,data)))throw const FormatException('新课表可能不完整，保留原存档');
      result=ScheduleArchive(original:data,semesterStart:old?.semesterStart??SemesterCalendar.defaultStart(data.semester),
        edits:old?.edits??const ScheduleEdits(),changes:old?.changes??const [],preferences:old?.preferences??schedulePreferences);
      if(!await _prefs.setString(scheduleArchivesKey,jsonEncode({..._object(scheduleArchivesKey),data.semester:result.toJson()})))throw StateError('保存失败');
      _loadArchives();
    });
    notifyListeners();
    return result;
  }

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

  (String, List<Object?>?)? _changesSource;

  void _loadChanges() {
    final items = _prefs.get(scheduleChangesKey);
    // prefs.reload() 后 List 实例会换，按内容比较才能命中缓存。
    final snapshot = account.isEmpty || originalSchedule == null
        ? null
        : items is List
        ? List<Object?>.of(items)
        : null;
    final previous = _changesSource;
    if (previous != null &&
        previous.$1 == scheduleChangesKey &&
        listEquals(previous.$2, snapshot)) {
      return;
    }
    _changesSource = (scheduleChangesKey, snapshot);
    changeHistory = const [];
    if (originalSchedule == null || account.isEmpty) return;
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

  Future<void> _publishSchedule() async {
    await widgets?.publishSchedule(
      schedule: schedule,
      semesterStart: semesterStart,
    );
  }

  ScheduleData _effectiveSchedule(ScheduleData base, ScheduleEdits value) =>
      schedulePreferences.apply(
        value.apply(base, semesterStart: semesterStart),
      );

  ScheduleData previewEdits(ScheduleEdits value) =>
      _effectiveSchedule(originalSchedule ?? _emptyTerm(), value);

  List<String> conflictsFor(ScheduleEdits value) =>
      newScheduleConflicts(schedule, previewEdits(value));

  Future<void> saveEdits(ScheduleEdits value) => _saveEdits(value, undo: false);

  Future<void> undoScheduleEdit() async {
    if (_undo.isNotEmpty) await _saveEdits(_undo.last, undo: true);
  }

  Future<void> restoreCloudEdits(ScheduleEdits value,DateTime start,int expectedRevision) =>
      _saveEdits(value,undo:false,cloudStart:start,cloudRevision:expectedRevision);

  Future<void> _saveEdits(ScheduleEdits value, {required bool undo,DateTime? cloudStart,int? cloudRevision}) async {
    final previousStart=semesterStart;
    final key = scheduleEditsKey;
    final previous = edits;
    // 冲突校验需跨引擎新鲜度保留 reload；小组件发布移出锁。
    await _write(reload: true, () async {
      final latest = _readOriginal();
      if (!_current ||
          key != scheduleEditsKey ||
          previous != edits ||
          (cloudStart!=null && (revision!=cloudRevision ||
              previousStart!=semesterStart || previousStart!=readSemesterStart(_prefs))) ||
          _prefs.get(key) != _editsSource ||
          ((previous.adjustments.isNotEmpty || value.adjustments.isNotEmpty) &&
              semesterStart != readSemesterStart(_prefs)) ||
          _preferencesSource !=
              (schedulePreferencesKey, _prefs.get(schedulePreferencesKey)) ||
          latest?.semester != originalSchedule?.semester ||
          latest?.fetchedAt != originalSchedule?.fetchedAt ||
          (undo && (_undo.isEmpty || _undo.last != value))) {
        throw StateError('账号或课表已变化');
      }
      if (!undo && value.adjustments != previous.adjustments) {
        for (final rule in value.adjustments.values) {
          if (rule != previous.adjustments[rule.target] &&
              (schedule == null ||
                  !rule.inTerm(editingSemesterStart, maxWeek))) {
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
      if(cloudStart!=null && cloudStart!=previousStart){
        await _prefs.setBool(semesterStartManualKey,true);
      }
      _mergeSchedule(startOverride:cloudStart);
      await _persistTerm();
    });
    notifyListeners();
    await _publishSchedule();
  }

  Future<void> saveSchedulePreferences(SchedulePreferences value) async {
    final key = schedulePreferencesKey;
    final term = scheduleEditsKey;
    await _write(reload: true, () async {
      if (!_current ||
          key != schedulePreferencesKey ||
          term != scheduleEditsKey ||
          _readOriginal()?.semester != originalSchedule?.semester) {
        throw StateError('账号或学期已变化');
      }
      await _prefs.setString(key, jsonEncode(value.toJson()));
      _reloadSchedule();
    });
    notifyListeners();
    await _publishSchedule();
  }

  void _reloadSchedule() {
    // Preserve object identity while an editor or detail sheet is open if an
    // unrelated cache refresh has not actually changed the timetable.
    final source = (_accountHash, _prefs.get(scheduleKey), scheduleEditsKey);
    if (_scheduleSource == source &&
        _editsSource == _prefs.get(scheduleEditsKey) &&
        _preferencesSource ==
            (schedulePreferencesKey, _prefs.get(schedulePreferencesKey)) &&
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

  /// 后台引擎在发布个人提醒前核对会话，以免覆盖新账号的系统提醒。
  Future<bool> identityCurrent(int expected) async {
    if (revision != expected) return false;
    await _prefs.reload().timeout(const Duration(seconds: 3));
    return _current && revision == expected;
  }
  Future<void> _invalidateSession() async {
    _revision++;
    await _prefs.setInt(_identityRevision, _revision);
    await _credentials.clearScheduleCookies();
    await _prefs.remove(scheduleAutoSyncAttemptKey);
  }

  Future<void> load() async {
    // 安全存储读取移出全局锁；锁内只做 reload+状态装配。
    var loadedAccount = '';
    var loadedPassword = '';
    try {
      loadedAccount = (await _credentials.readAccount())?.trim() ?? '';
      loadedPassword = await _credentials.readPassword() ?? '';
    } catch (_) {
      loadedAccount = '';
      loadedPassword = '';
    }
    await _write(reload: true, () async {
      account = loadedAccount;
      password = loadedPassword;
      _profile = StudentProfile.decode(_prefs.getString(_profileKey));
      _revision = _prefs.getInt(_identityRevision) ?? 0;
      _undo.clear();
      _reloadSchedule();
      // 备份自愈：主缓存还在但备份缺失（旧版本保存的课表）时补写，
      // 之后主缓存丢失也能恢复，不会变「尚未同步课表」。
      final current = originalSchedule;
      if (current != null &&
          current.courses.isNotEmpty &&
          (_prefs.getString(scheduleBackupKey) ?? '').isEmpty) {
        await _prefs.setString(
          scheduleBackupKey,
          jsonEncode({...current.toJson(), 'owner': _accountHash}),
        );
      }
      if (schedule != null && readSemesterStart(_prefs) != semesterStart) {
        await _persistTerm();
      }
    });
  }

  Future<void> reloadCaches({bool publish = false}) async {
    var changed = false;
    await _write(reload: true, () async {
      if (!_current) return;
      final before = (
        schedule,
        originalSchedule,
        edits,
        semesterStart,
        schedulePreferences,
        scheduleArchives,
        changeHistory,
      );
      _reloadSchedule();
      final after = (
        schedule,
        originalSchedule,
        edits,
        semesterStart,
        schedulePreferences,
        scheduleArchives,
        changeHistory,
      );
      // 每次回前台都会走到这里；无变化时不广播，避免整棵 watch 树重建。
      changed = before != after;
    });
    if (changed) notifyListeners();
    // 小组件发布移出锁（内容去重在发布器内）。
    if (publish) await _publishSchedule();
  }

  Future<void> _persistTerm() async {
    if (semesterStart == null) return;
    await _prefs.setString(semesterStartKey, semesterStart!.toIso8601String());
    await _prefs.setString(semesterStartForKey, schedule?.semester ?? '');
  }

  Future<void> saveSchedule(
    ScheduleData value, {
    int? expectedRevision,
    String? cookies,
    WidgetPublisher? publisher,
    RefreshLease? lease,
    ScheduleReviewRequired? confirmation,
  }) async {
    // 保存重活（旧缓存 JSON 解码、整表 toJson/jsonEncode、
    // 变动 diff、确认校验编码）先在 isolate 算好：此前全在
    // 主线程锁内同步跑，同步尾段整帧被占、切页滑动掉帧。
    // 锁内只校验快照未被跨引擎改动 + 写主缓存；快照变了
    // （极少）才在主线程按同一函数重算。
    final rawMain = _prefs.getString(scheduleKey);
    final rawBackup = _prefs.getString(scheduleBackupKey);
    final owner = _accountHash;
    final accountEmpty = account.isEmpty;
    // 小课表直接算：isolate 启动开销比几 KB 编码还大；
    // 大缓存/多课程才值得转移（与通知解码 64KB 阈值同理）。
    final heavy =
        (rawMain?.length ?? 0) > 16 * 1024 || value.courses.length > 60;
    var prepared = heavy
        ? await Isolate.run(
            () => prepareScheduleSave(
              value: value,
              rawMain: rawMain,
              rawBackup: rawBackup,
              owner: owner,
              accountEmpty: accountEmpty,
            ),
          )
        : prepareScheduleSave(
            value: value,
            rawMain: rawMain,
            rawBackup: rawBackup,
            owner: owner,
            accountEmpty: accountEmpty,
          );
    // extras（备份/安全存储/归档恢复/小组件发布）移出全局锁：
    // 锁内只做校验+主缓存写入，不再让发布/安全存储挂起占锁
    // 拖住后续所有写入。
    ({
      String encoded,
      ScheduleArchive? returning,
      List<ScheduleChange> changes,
    })?
    pending;
    // 保存走可抢占锁等待：队列被挂起的后台写入占住时 2 秒
    // 跳过直接写，不再无界排队耗到「保存课表超时」。
    await _write(
      reload: true,
      waitTimeout: const Duration(seconds: 2),
      () async {
        if (!_current ||
            (lease != null && !_owns(lease)) ||
            (expectedRevision != null && expectedRevision != _revision)) {
          throw StateError('教务账号或同步请求已更改');
        }
        if (_prefs.getString(scheduleKey) != rawMain ||
            _prefs.getString(scheduleBackupKey) != rawBackup) {
          prepared = prepareScheduleSave(
            value: value,
            rawMain: _prefs.getString(scheduleKey),
            rawBackup: _prefs.getString(scheduleBackupKey),
            owner: owner,
            accountEmpty: accountEmpty,
          );
        }
        final latest = prepared.latest;
        if (confirmation != null &&
            (revision != confirmation.revision ||
                prepared.latestJson != confirmation._baseline ||
                prepared.candidateJson != confirmation._candidate)) {
          throw StateError('课表已变化，请重新同步');
        }
        if (latest != null && latest.fetchedAt.isAfter(value.fetchedAt)) {
          return;
        }
        if(latest!=null&&validSemester(latest.semester)&&!validSemester(value.semester)){
          throw const FormatException('无法确认学期，已保留原课表');
        }
        if (confirmation == null && prepared.reviewNeeded) {
          throw ScheduleReviewRequired._(latest!, value, revision);
        }
        final switching = latest?.semester != value.semester;
        if (switching && (latest != null || _localTerm != value.semester)) {
          await _bounded(_archiveCurrent(), 3);
        }
        _loadPreferences();
        final returning = switching
            ? scheduleArchives
                  .where((a) => a.semester == value.semester)
                  .firstOrNull
            : null;
        // 主缓存与备份复用同一编码字符串（isolate 已算好）。
        await _prefs.setString(scheduleKey, prepared.encoded);
        _undo.clear();
        originalSchedule = value;
        _mergeSchedule(startOverride: returning?.semesterStart);
        if (switching) _loadArchives();
        pending = (
          encoded: prepared.encoded,
          returning: returning,
          changes: prepared.changes,
        );
      },
    );
    final extras = pending;
    if (extras == null) return;
    // 先 notify 让界面用新课表重建，extras（备份/安全存储/
    // 小组件发布）随后有界执行：此前 extras 全跑完才 notify，
    // 同步完成瞬间界面还要等发布编码与通道往返。
    notifyListeners();
    await _bounded(
      _saveScheduleExtras(
        value,
        encoded: extras.encoded,
        cookies: cookies,
        publisher: publisher,
        returning: extras.returning,
        changes: extras.changes,
      ),
      6,
    );
  }

  /// 主缓存写入后的后置项：备份、安全存储、归档恢复、变更
  /// 记录、小组件发布。整体与单项都有界，失败不回滚主课表。
  Future<void> _saveScheduleExtras(
    ScheduleData value, {
    required String encoded,
    String? cookies,
    WidgetPublisher? publisher,
    ScheduleArchive? returning,
    required List<ScheduleChange> changes,
  }) async {
    // 已被更新的课表取代时旧 extras 整体放弃，避免旧备份/归档
    // 恢复覆盖新数据（extras 移出锁后可能与下一次保存交错）。
    final current = originalSchedule;
    if (current != null && current.fetchedAt.isAfter(value.fetchedAt)) {
      return;
    }
    // 备份写最新一份（含首次保存）：与主缓存同一编码字符串，
    // 主缓存丢失时自动恢复。
    if (value.courses.isNotEmpty) {
      await _bounded(_prefs.setString(scheduleBackupKey, encoded), 3);
    }
    if (cookies != null) {
      await _bounded(_credentials.saveScheduleCookies(cookies), 3);
      if (passwordRejected) {
        await _bounded(_prefs.remove(_rejectedRevision), 2);
      }
    }
    if (returning != null) {
      await _bounded(
        _prefs.setString(
          semesterStartKey,
          returning.semesterStart.toIso8601String(),
        ),
        2,
      );
      await _bounded(_prefs.setString(semesterStartForKey, value.semester), 2);
      // Keep the archived calibration when the account or semester changes.
      await _bounded(
        _prefs.setBool(
          semesterStartManualKey,
          returning.semesterStart != SemesterCalendar.defaultStart(value.semester),
        ),
        2,
      );
      if (returning.edits.isEmpty) {
        await _bounded(_prefs.remove(scheduleEditsKey), 2);
      } else {
        await _bounded(
          _prefs.setString(
            scheduleEditsKey,
            jsonEncode(returning.edits.toJson()),
          ),
          2,
        );
      }
      if (returning.changes.isEmpty) {
        await _bounded(_prefs.remove(scheduleChangesKey), 2);
      } else {
        await _bounded(
          _prefs.setStringList(scheduleChangesKey, [
            for (final batch in returning.changes) jsonEncode(batch.toJson()),
          ]),
          2,
        );
      }
      final archives = _object(scheduleArchivesKey)..remove(value.semester);
      await _bounded(
        _prefs.setString(scheduleArchivesKey, jsonEncode(archives)),
        2,
      );
      _mergeSchedule();
    }
    _loadChanges();
    if (changes.isNotEmpty) {
      changeHistory = [
        ScheduleChangeBatch(value.fetchedAt, changes),
        ...changeHistory.take(ScheduleChangeBatch.historyLimit - 1),
      ];
      await _bounded(
        _prefs.setStringList(
          scheduleChangesKey,
          changeHistory.map((batch) => jsonEncode(batch.toJson())).toList(),
        ),
        2,
      );
    }
    await _bounded(_persistTerm(), 2);
    final target = publisher ?? widgets;
    if (target != null) {
      await _bounded(target.setError(false), 3);
      await _bounded(
        target.publishSchedule(
          schedule: schedule,
          semesterStart: semesterStart,
        ),
        5,
      );
    }
  }

  Future<void> setSemesterStart(DateTime date) async {
    await _write(() async {
      await _prefs.setBool(semesterStartManualKey, true);
      originalSchedule = _readOriginal();
      _mergeSchedule(startOverride: SemesterCalendar.mondayOf(date));
      await _persistTerm();
    });
    notifyListeners();
    await _publishSchedule();
  }

  /// 官网校历开学日：非手动校准时优先采用，手动值不被覆盖。
  Future<void> applyOfficialTermStart(DateTime date) async {
    final monday = SemesterCalendar.mondayOf(date);
    // 无变化时连锁都不进：校历刷新每次 resume 都可能走到这里。
    if (semesterStart == monday) return;
    var changed = false;
    await _write(() async {
      if (_prefs.getBool(semesterStartManualKey) ?? false) return;
      if (semesterStart == monday) return;
      originalSchedule = _readOriginal();
      _mergeSchedule(startOverride: monday);
      await _persistTerm();
      changed = true;
    });
    if (!changed) return;
    notifyListeners();
    await _publishSchedule();
  }

  Future<void> saveSetup({
    required String account,
    required String password,
    StudentProfile? student,
  }) async {
    var switched = false;
    await _write(() async {
      final trimmedAccount = account.trim();
      if (!_current) throw StateError('教务账号已更改');
      switched = this.account != trimmedAccount;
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
      _profile = StudentProfile.decode(_prefs.getString(_profileKey));
      if (switched) {
        _loadPreferences();
        _loadArchives();
      }
      this.password = password;
      if (student != null &&
          await _prefs.setString(_profileKey, jsonEncode(student.toJson()))) {
        _profile = student;
      }
    });
    notifyListeners();
    // 切账号后清掉小组件旧课表：发布移出锁。
    if (switched) {
      await widgets?.setError(false);
      await _publishSchedule();
    }
  }

  // An account-only change leaves setup incomplete until a password is set.
  Future<void> updateAccount(String value, {String password = ''}) async {
    final trimmed = value.trim();
    if (trimmed.isEmpty || trimmed == account) return;
    await saveSetup(account: trimmed, password: password);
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

  DateTime? get scheduleAutoSyncAttempt =>
      DateTime.tryParse(_prefs.getString(scheduleAutoSyncAttemptKey) ?? '');

  Future<bool> markScheduleAutoSyncAttempt(
    DateTime value, {
    RefreshLease? lease,
  }) => _write(reload: true, () async {
    if (!_current || (lease != null && !_owns(lease))) return false;
    return _prefs.setString(
      scheduleAutoSyncAttemptKey,
      value.toIso8601String(),
    );
  });

  static const _rejectedRevision = 'refresh.rejected_revision';
  bool get passwordRejected => _prefs.get(_rejectedRevision) == revision;

  Future<void> markPasswordRejected(RefreshLease lease) =>
      _write(reload: true, () async {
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

  // Cookie 读写是纯安全存储操作，不进全局锁（同步开始阶段曾
  // 在锁队列后等）；用 revision 前后校验防串账号。
  Future<String?> readScheduleCookies() async {
    final owner = revision;
    if (!_current) return null;
    final raw = await _credentials.readScheduleCookies();
    return owner == revision ? raw : null;
  }

  Future<void> saveScheduleCookies(String value) async {
    final owner = revision;
    if (!_current || owner != revision) throw StateError('教务账号已更改');
    await _credentials.saveScheduleCookies(value);
    if (owner != revision) throw StateError('教务账号已更改');
  }

  Future<void> _clearScheduleCache() async {
    _undo.clear();
    _editsSource = _scheduleSource = _archivesSource = _changesSource = null;
    scheduleArchives = const [];
    originalSchedule = null;
    changeHistory = const [];
    edits = const ScheduleEdits();
    schedule = null;
    semesterStart = null;
    await _prefs.remove(semesterStartKey);
    await _prefs.remove(semesterStartForKey);
    await _prefs.remove(semesterStartManualKey);
    await _prefs.remove(scheduleKey);
    await _prefs.remove(scheduleBackupKey);
    await _prefs.remove(scheduleAutoSyncAttemptKey);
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

  static DateTime? readSemesterStart(SharedPreferences prefs) =>
      DateTime.tryParse(prefs.getString(semesterStartKey) ?? '');
}

/// 保存课表的重活预计算（后台 isolate 执行）：旧缓存解码、
/// 整表编码、变动 diff、疑似截断判定、确认校验编码。
/// 与主线程回退路径共用同一函数，保证结果一致。
({
  String encoded,
  String candidateJson,
  String latestJson,
  ScheduleData? latest,
  List<ScheduleChange> changes,
  bool reviewNeeded,
})
prepareScheduleSave({
  required ScheduleData value,
  required String? rawMain,
  required String? rawBackup,
  required String owner,
  required bool accountEmpty,
}) {
  ScheduleData? decode(String? raw, {required bool ownerRequired}) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw);
      if (json is Map) {
        if (ownerRequired
            ? json['owner'] != owner
            : json['owner'] != null && json['owner'] != owner) {
          return null;
        }
        return ScheduleData.fromJson(Map<String, dynamic>.from(json));
      }
    } catch (_) {}
    return null;
  }

  // 与 _readOriginal 一致：主缓存优先，缺失/损坏用备份兜底。
  final latest =
      decode(rawMain, ownerRequired: false) ??
      decode(rawBackup, ownerRequired: true);
  final valueJson = value.toJson();
  return (
    encoded: jsonEncode({...valueJson, 'owner': owner}),
    candidateJson: jsonEncode(valueJson),
    latestJson: jsonEncode(latest?.toJson()),
    latest: latest,
    changes: scheduleChanges(accountEmpty ? null : latest, value),
    reviewNeeded:
        latest != null && ScheduleReviewRequired.needed(latest, value),
  );
}
