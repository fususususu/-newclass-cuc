import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/exams/academic_data.dart';
import '../../core/storage/settings_store.dart';
import '../../core/schedule/semester_form.dart';
import '../backup/backup_data.dart';
import '../backup/backup_service.dart';
import '../exams/academic_store.dart';
import '../tasks/task_store.dart';
import 'sync_timetable.dart';
import 'sync_transport.dart';

const syncScopes = {
  'schedule': '课表',
  'tasks': '待办',
  'exams': '个人考试',
  'preferences': '个人设置',
};
const selection = {BackupItem.appearance, BackupItem.preferences};

class SyncEngine extends ChangeNotifier {
  SyncEngine(this.store, this.exams, this.cloud, this.prefs)
    : owner = store.studentOwner,
      revision = store.revision,
      tasks = TaskStore.of(store);
  final SettingsStore store;
  final AcademicStore exams;
  final TaskStore tasks;
  final SyncTransport cloud;
  final SharedPreferences prefs;
  final String owner;
  final int revision;
  String get prefix => 'sync2.${cloud.keys.namespace}.${cloud.device}';
  bool _again = false;
  bool _closed = false, busy = false, revoked = false;
  bool get active =>
      !_closed && owner == store.studentOwner && revision == store.revision;
  final messages = <String, String>{};
  final conflicts = <String, ({int version, String local})>{};
  List<Document> devices = [];
  bool enabled(String scope) =>
      prefs.getBool('$prefix.$scope.on') ?? (scope == 'schedule');
  Future<void> toggle(String scope, bool value) async {
    await prefs.setBool('$prefix.$scope.on', value);
    if (!active) return;
    messages.remove(scope);
    notifyListeners();
    if (value) await sync();
  }

  void guard() {
    if (!active) throw const SyncFailure('账号已切换');
  }

  Future<Document> snapshot(String scope) async {
    guard();
    switch (scope) {
      case 'schedule':
        return timetableDocument(store);
      case 'tasks':
        await tasks.ensureLoaded();
        if (tasks.failed) throw const SyncFailure('本机待办未就绪');
        return {'items': tasks.cloudItems()};
      case 'exams':
        await exams.ensureLoaded();
        if (!exams.ready) throw const SyncFailure('考试安排未就绪');
        return exams.cloudAgenda.toJson();
      case 'preferences':
        final data = await BackupService(store)
            .capture(selection, includeCredentials: false);
        return jsonDecode(data.encode()) as Document;
      default:
        throw const FormatException();
    }
  }

  bool fresh(String scope, Document doc) => switch (scope) {
    'schedule' => store.edits.isEmpty,
    'tasks' => (doc['items'] as List).isEmpty,
    'exams' => syncDigest(doc) == syncDigest(const PersonalAgenda().toJson()),
    'preferences' =>
      !prefs.containsKey('app_palette') &&
          !prefs.containsKey('home.modules.v1') &&
          !prefs.containsKey(store.schedulePreferencesKey),
    _ => false,
  };
  Future<void> apply(String scope, Document data, Document before) async {
    guard();
    switch (scope) {
      case 'schedule':
        final edits = editsForCloud(store, data);
        await store.restoreCloudEdits(
          edits,
          DateTime.parse(data['start']),
          revision,
        );
      case 'tasks':
        await tasks.restoreCloud(
          tasks.session,
          data['items'],
          jsonEncode(before['items']),
        );
      case 'exams':
        final agenda = PersonalAgenda.fromJson(data);
        await exams.restoreCloud(exams.session, exams.cloudAgenda, agenda);
      case 'preferences':
        final settings = BackupData.decode(jsonEncode(data), encrypted: false);
        await BackupService(store).apply(settings, selection);
    }
  }

  String channel(String scope){
    if(scope!='schedule')return scope;
    final term=store.schedule?.semester??'';
    if(!validSemester(term))throw const SyncFailure('未识别学期，暂停课表云同步');
    return 'schedule-$term';
  }
  String anchorKey(String scope) => '$prefix.${channel(scope)}.anchor';
  Document anchor(String scope) =>
      jsonDecode(prefs.getString(anchorKey(scope)) ?? '{"version":0}')
          as Document;
  Future<void> _record(
    String scope,
    int version,
    String digest,
    String label,
  ) async {
    guard();
    if (!await prefs.setString(
      anchorKey(scope),
      jsonEncode({'version': version, 'digest': digest, 'revision': revision}),
    )) {
      throw const SyncFailure('无法保存版本记录');
    }
    conflicts.remove(scope);
    messages[scope] = '$label · 第 $version 版';
  }

  Future<void> _one(
    String scope, {
    String? prefer,
    int? restore,
    int? expected,
  }) async {
    final path=channel(scope);
    void checkTerm(){
      guard();
      if(path!=channel(scope))throw const SyncFailure('学期已切换，已停止上一学期的同步');
    }
    final local = await snapshot(scope);
    final hash = syncDigest(local);
    final last = anchor(scope);
    guard();
    final remote = await cloud.read(path);
    checkTerm();
    final latest = remote['version'] as int;
    final base = last['revision'] == revision ? last['version'] as int : 0;
    if (latest < (last['version'] as int)) {
      throw const SyncFailure('云端版本倒退，已暂停写入');
    }
    final data = remote['data'] as Document?;
    var action = chooseSync(
      base: base,
      latest: latest,
      previous: last['digest'],
      local: hash,
      remote: data == null ? null : syncDigest(data),
      fresh: fresh(scope, local),
    );
    if (scope == 'schedule' && data != null && data['term'] != local['term']) {
      throw const SyncFailure('云端学期不符，已保留本机课表');
    }
    if (prefer != null) {
      final prior = conflicts[scope];
      if (prior == null || prior.version != latest || prior.local != hash) {
        throw const SyncFailure('版本已变化，请重新核对');
      }
      action = prefer == 'cloud' ? SyncAction.download : SyncAction.upload;
    }
    Document? historical;
    if (restore != null) {
      if (expected != latest ||
          action == SyncAction.conflict ||
          action == SyncAction.upload) {
        throw const SyncFailure('请先完成当前同步再恢复');
      }
      historical = (await cloud.read(path, restore))['data'] as Document;
      action = SyncAction.download;
    }
    if (!enabled(scope) || syncDigest(await snapshot(scope)) != hash) {
      throw const SyncFailure('本机内容已变化，稍后重新检查');
    }
    checkTerm();
    switch (action) {
      case SyncAction.same:
        await _record(scope, latest, hash, '已同步');
      case SyncAction.conflict:
        conflicts[scope] = (version: latest, local: hash);
        messages[scope] = '两端都有修改，已保留本机和云端版本';
      case SyncAction.upload:
        final v = await cloud.publish(path, latest, local);
        checkTerm();
        await _record(scope, v, hash, '已备份');
      case SyncAction.download:
        final next = historical ?? data!;
        // A historical restore must win the server comparison before replacing
        // local state. Losing the race leaves both local and remote untouched.
        var version = latest;
        if (historical != null) {
          if (scope == 'schedule') editsForCloud(store, next);
          version = await cloud.publish(path, latest, historical);
          checkTerm();
          if (syncDigest(await snapshot(scope)) != hash) {
            throw const SyncFailure('恢复期间本机有新修改，已保留本机内容');
          }
        }
        checkTerm();
        await apply(scope, next, local);
        checkTerm();
        final restored = await snapshot(scope);
        await _record(scope, version, syncDigest(restored), '已恢复');
    }
  }

  Future<void> sync({
    String? only,
    String? prefer,
    int? restore,
    int? expected,
  }) async {
    if (!active || revoked) return;
    if (busy) {
      if (only == null) _again = true;
      return;
    }
    busy = true;
    notifyListeners();
    try {
      for (final scope in syncScopes.keys) {
        if (!active || !enabled(scope) || (only != null && scope != only)) {
          continue;
        }
        try {
          await _one(
            scope,
            prefer: prefer,
            restore: restore,
            expected: expected,
          );
        } on SyncFailure catch (e) {
          messages[scope] = e.message;
          if (e.status == 403) {
            revoked = true;
            break;
          }
        } on TimeoutException {
          messages[scope] = '云端超时，已保留本机数据';
        } catch (e) {
          messages[scope] = '同步未完成，已保留原始版本（${e.runtimeType}）';
        }
      }
    } finally {
      busy = false;
      if (active) notifyListeners();
      if (active && _again) {
        _again = false;
        unawaited(sync());
      }
    }
  }

  Future<List<Document>> history(String scope) async =>
      ((await cloud.request('${channel(scope)}/history'))['history'] as List)
          .cast<Document>();
  Future<void> listDevices([String? revoke]) async {
    final r = revoke == null
        ? await cloud.request('devices')
        : await cloud.request('devices/revoke', {'device': revoke});
    if (!active) return;
    devices = (r['devices'] as List).cast<Document>();
    notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    cloud.close();
    super.dispose();
  }
}
