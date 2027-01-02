import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/exams/academic_data.dart';
import '../../core/exams/exam_ledger.dart';
import '../../core/exams/exam_record.dart';
import '../../core/storage/settings_store.dart';
import '../../core/student/student_job.dart';
import '../../core/student/student_numbers.dart';
import '../../data/academic_cache.dart';
import '../../data/academic_sync.dart';
import '../../data/exam_reminders.dart';
import '../notices/notices.dart';
import '../notices/notice_insights.dart';

typedef AcademicSession = ({String owner, int revision});
typedef _MatchInput = ({
  ProjectionInput input,
  Map<String, Map<String, dynamic>> notices,
  Map<String, NoticeChoice> choices,
});
typedef _Result = ({
  List<PersonalExam> exams,
  Map<String, PersonalNotice> notices,
});

_Result _match(_MatchInput job) {
  final exams=matchExams(job.input);
  final notices=matchNotices(
    job.notices,
    job.choices,
    job.input.profile,
    job.input.account,
    StudentNumbers(job.input.localKey),
    job.input.courses,
    examSources:{for(final exam in exams)if(exam.active && !exam.original.manual)
      articleKey(exam.original.source)},
  );
  return (exams:exams,notices:notices);
}

/// 日程投影是独立的监听对象，更新本对象不会调用课表服务或通知整棵设置树。
class AcademicStore extends ChangeNotifier {
  AcademicStore(
    this.settings, {
    AcademicCache? cache,
    ExamReminders? reminders,
    AcademicSync? sync,
    this.clock = DateTime.now,
    this.background = false,
  }) : _cache = cache ?? AcademicCache(),
       _reminders = reminders ?? DeviceExamReminders(),
       _sync = sync ?? AcademicSync() {
    _identity = session;
    _profile = settings.student;
    _schedule = settings.schedule;
    settings.addListener(_settingsChanged);
  }

  final SettingsStore settings;
  final AcademicCache _cache;
  final ExamReminders _reminders;
  final AcademicSync _sync;
  final DateTime Function() clock;
  final bool background;
  bool _disposed = false;
  bool _started = false;
  bool _ready = false;
  bool _updating = false;
  bool _matching = false;
  int _sequence = 0;
  int? _stamp;
  DateTime? _lastCheck;
  late AcademicSession _identity;
  Object? _profile, _schedule;
  AcademicCatalog _catalog = const AcademicCatalog();
  PersonalAgenda _agenda = const PersonalAgenda();
  _Result _result = (exams: const [], notices: const {});
  List<int>? _key;
  Future<void>? _loading, _refreshing;
  Future<void> _writing = Future.value();
  Timer? _delay;
  String? message;
  String? reminderMessage;

  AcademicSession get session =>
      (owner: settings.studentOwner, revision: settings.revision);
  bool _current(AcademicSession owner) =>
      !_disposed && owner == session && settings.isConfigured;
  bool get ready => _ready && _current(_identity);
  bool get busy => _updating || _matching;
  DateTime? get lastSuccess => _catalog.examsChecked;
  List<PersonalExam> get exams => ready ? _result.exams : const [];
  Map<String, PersonalNotice> get notices => ready ? _result.notices : const {};
  Iterable<PersonalExam> get active => exams.where((e) => e.active);
  Iterable<PersonalExam> get review => exams.where((e) => e.needsReview);

  /// 复用已导入的结构化行，阅读考表时不再下载含他人学号的文件。
  List<ExamRecord> publicRows(String url) {
    final digest = _catalog.resources[url]?['hash'];
    if (digest == null) return const [];
    return _catalog.exams
        .where((e) => e.fileVersion == digest && !e.missing)
        .toList();
  }

  PersonalExam? find(String id) =>
      exams.where((e) => e.original.id == id).firstOrNull;

  Future<void> inspect(NoticeItem item) async {
    final owner = session;
    await ensureLoaded();
    await _refreshing;
    if (!ready || !_current(owner) || notices.containsKey(articleKey(item.url))) {
      return;
    }
    await refresh(listed: [item]);
  }

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  void _settingsChanged() {
    if (_disposed) return;
    final changed = _identity != session;
    final profileChanged = _profile != settings.student;
    final rematch = profileChanged || _schedule != settings.schedule;
    _profile = settings.student;
    _schedule = settings.schedule;
    if (changed) {
      _identity = session;
      _sequence++;
      _result = (exams: const [], notices: const {});
      _agenda = const PersonalAgenda();
      _ready = false;
      _matching = false;
      _loading = null;
      _lastCheck = null;
      message = null;
      reminderMessage = null;
      _delay?.cancel();
      _emit();
      if (!_started) return;
      final owner = _identity;
      unawaited(
        _reminders
            .reconcile(settings, owner.revision, const [], switching: true)
            .catchError((_) {
              if (owner == session) reminderMessage = '未能清理系统提醒，请检查系统通知设置';
            }),
      );
      if (settings.isConfigured) {
        unawaited(ensureLoaded());
        if (!background) {
          _delay = Timer(
            const Duration(seconds: 4),
            () => unawaited(refresh()),
          );
        }
      }
    } else if (rematch && _ready) {
      if (profileChanged) {
        _result = (exams: const [], notices: const {});
      }
      unawaited(_project());
    }
  }

  Future<void> ensureLoaded() {
    _started = true;
    if (_disposed || !settings.isConfigured || ready) return Future.value();
    final owner = session;
    return _loading ??= _load(owner).whenComplete(() {
      if (owner == session) _loading = null;
    });
  }

  Future<void> _load(AcademicSession owner) async {
    try {
      final agenda = await _cache.loadAgenda(owner.owner);
      if (!_current(owner)) return;
      _agenda = agenda;
      _key ??= await _cache.localKey();
      if (!_current(owner)) return;
      await _loadPublic();
      if (_current(owner)) await _project();
    } catch (_) {
      if (!_current(owner)) return;
      message = '本机缓存暂不可用，请解锁设备后重试。课表不受影响。';
      _emit();
    }
  }

  Future<void> _loadPublic() async {
    final stamp = await _cache.stamp();
    if (stamp == _stamp) return;
    final catalog = await _cache.loadCatalog();
    if (catalog.generation >= _catalog.generation) {
      _catalog = catalog;
      _stamp = stamp;
    }
  }

  Future<void> _project() async {
    final owner = session;
    if (!_current(owner) || _key == null) return;
    final serial = ++_sequence;
    _matching = true;
    _emit();
    try {
      final input = (
        records: _catalog.exams,
        manual: _agenda.manual,
        preferences: _agenda.preferences,
        profile: settings.student,
        account: settings.account,
        localKey: _key!,
        courses:
            settings.schedule?.courses.map((e) => e.name).toSet() ?? <String>{},
      );
      final output = await studentJob(_match, (
        input: input,
        notices: _catalog.notices,
        choices: _agenda.choices,
      ));
      if (!_current(owner) || serial != _sequence) return;
      _result = output;
      _ready = true;
      _matching = false;
      _emit();
      try {
        await _reminders.reconcile(settings, owner.revision, output.exams);
        if (_current(owner) && serial == _sequence) reminderMessage = null;
      } catch (_) {
        if (_current(owner) && serial == _sequence) {
          reminderMessage = '系统提醒未更新，请检查通知权限后重试';
        }
      }
    } catch (_) {
      if (_current(owner) && serial == _sequence) message = '本地匹配失败，已保留上次可用数据';
    } finally {
      if (_current(owner) && serial == _sequence) {
        _matching = false;
        _emit();
      }
    }
  }

  /// 全前台共用一个在途任务。后台通过文件租约与前台互斥，个人资料
  /// 的改动只触发 _project，不会启动官网或教务请求。
  Future<void> refresh({bool manual = false, List<NoticeItem>? listed}) {
    if (_disposed || !settings.isConfigured) return Future.value();
    return _refreshing ??= _update(
      manual,
      listed,
    ).whenComplete(() => _refreshing = null);
  }

  Future<void> _update(bool manual, List<NoticeItem>? listed) async {
    final owner = session;
    await ensureLoaded();
    if (!_current(owner) || !ready) return;
    String? lease;
    var success = false;
    try {
      final oldStamp = _stamp;
      await _loadPublic();
      if (!_current(owner)) return;
      if (_stamp != oldStamp) await _project();
      final now = clock();
      if (!manual &&
          listed == null &&
          _lastCheck != null &&
          now.difference(_lastCheck!) < const Duration(minutes: 10)) {
        return;
      }
      _lastCheck = now;
      lease = await _cache.claim(now, manual: manual || listed != null);
      if (lease == null || !_current(owner)) return;
      await _loadPublic();
      if (!_current(owner)) return;
      _updating = true;
      _emit();
      final updated = await _sync.check(
        _catalog,
        _key!,
        manual: manual,
        listed: listed,
        now: now,
      );
      if (_disposed) return;
      if (updated.data != _catalog) {
        await _cache.saveCatalog(updated.data);
        _catalog = updated.data;
        _stamp = await _cache.stamp();
        if (ready) await _project();
      }
      success = updated.ok;
      if (_current(owner)) message = updated.warning;
    } catch (_) {
      if (_current(owner)) message = '官网暂不可用，正在显示上次成功保存的内容';
    } finally {
      if (lease != null) {
        try {
          await _cache.release(
            lease,
            clock(),
            success: success,
            targeted: listed != null,
          );
        } catch (_) {}
      }
      _updating = false;
      _emit();
    }
  }

  Future<bool> requestReminder() async {
    try {
      return await _reminders.request();
    } catch (_) {
      return false;
    }
  }

  Future<void> _change(
    AcademicSession owner,
    PersonalAgenda Function(PersonalAgenda) edit,
  ) {
    final next = _writing.then((_) async {
      if (!ready || !_current(owner)) throw StateError('当前账号不可用');
      final updated = edit(_agenda);
      await _cache.saveAgenda(owner.owner, updated);
      if (!_current(owner)) return;
      _agenda = updated;
      await _project();
    });
    _writing = next.catchError((_) {});
    return next;
  }

  Future<void> changeExam(
    AcademicSession owner,
    PersonalExam exam,
    Map<String, dynamic> fields,
  ) => _change(owner, (agenda) {
    final e = exam.original;
    if (find(e.id)?.original.version != e.version) {
      throw StateError('原安排已变化，请核对');
    }
    final current = agenda.preferences[e.id] ?? const ExamPreference();
    final preference = current.update({
      'version': e.version,
      if (exam.stale) ...{
        'include': null,
        'hidden': false,
        'edit': null,
        'minutes': null,
      },
      ...fields,
    });
    return agenda.replace(
      preferences: {...agenda.preferences, e.id: preference},
    );
  });
  // Only the personal agenda is portable. The official account matching index stays local.
  PersonalAgenda get cloudAgenda => _agenda;
  Future<void> restoreCloud(AcademicSession owner,PersonalAgenda before, PersonalAgenda value) =>
    _change(owner,(current){
      if(!identical(before,current)) throw StateError('考试安排已变化');
      if(value.manual.any((e)=>!e.manual))throw const FormatException('非个人考试');
      return value;
    });

  Future<void> saveManual(AcademicSession owner, ExamRecord value) =>
      _change(owner, (agenda) {
        if (!value.manual) throw ArgumentError('只能手动保存个人考试');
        final prefs = {...agenda.preferences};
        if (prefs.containsKey(value.id)) {
          prefs[value.id] = prefs[value.id]!.update({'version': value.version});
        }
        return agenda.replace(
          manual: [
            for (final e in agenda.manual)
              if (e.id != value.id) e,
            value,
          ],
          preferences: prefs,
        );
      });
  Future<void> removeManual(AcademicSession owner, ExamRecord value) =>
      _change(owner, (agenda) {
        if (!value.manual) throw ArgumentError('不能删除官方安排');
        return agenda.replace(
          manual: agenda.manual.where((e) => e.id != value.id).toList(),
          preferences: {...agenda.preferences}..remove(value.id),
        );
      });
  Future<void> decideNotice(
    AcademicSession owner,
    String id,
    String version,
    bool? include,
  ) => _change(owner, (agenda) {
    if (notices[id]?.info.version != version) throw StateError('公告已更新，请重新核对');
    final entries = {...agenda.choices}..remove(id);
    if (include != null) entries[id] = NoticeChoice(version, include);
    return agenda.replace(choices: entries);
  });

  @override
  void dispose() {
    _disposed = true;
    _sequence++;
    _delay?.cancel();
    settings.removeListener(_settingsChanged);
    _sync.cancel();
    super.dispose();
  }
}
