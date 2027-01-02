import 'dart:convert';

import 'package:campus_bridge/campus_bridge.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/storage/settings_store.dart';
import '../../core/widgets/planner_bridge.dart';
import '../schedule/cat_profile.dart';
import 'task_images.dart';
import 'task_model.dart';

typedef TaskSession = ({String key, int revision});

class TaskStore extends ChangeNotifier {
  TaskStore(
    this.settings, {
    this.publish = publishTasks,
    this.clock = DateTime.now,
    TaskImages? attachments,
  }) : images = attachments ?? _images;

  static final _instances = Expando<TaskStore>();
  static final _images = TaskImages();
  static const _prefix = 'tasks.v1.';
  static TaskStore of(SettingsStore settings) =>
      _instances[settings] ??= TaskStore(settings);

  final SettingsStore settings;
  final Future<void> Function(List<Map<String, dynamic>>) publish;
  final DateTime Function() clock;
  final TaskImages images;
  TaskSession? _loaded;
  List<TaskItem> _items = const [];
  bool _failed = false;
  Future<void>? _loading;

  TaskSession get session => (
    key: settings.isConfigured
        ? '$_prefix${sha256.convert(utf8.encode(settings.account.trim()))}'
        : '',
    revision: settings.revision,
  );
  bool get ready => _loaded == session;
  bool get failed => ready && _failed;
  List<TaskItem> get items => ready ? _items : const [];

  Future<void> ensureLoaded() async {
    while (!ready) {
      await (_loading ??= sync().whenComplete(() => _loading = null));
    }
  }

  static List<TaskItem> _read(SharedPreferences prefs, String key) {
    if (key.isEmpty || !prefs.containsKey(key)) return [];
    final data = jsonDecode(prefs.getString(key)!) as List;
    return data
        .map((e) => TaskItem.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> _clean(SharedPreferences prefs) async {
    if (!images.supported) return;
    final referenced = <String>{};
    try {
      for (final key in prefs.getKeys().where(
        (key) => key.startsWith(_prefix),
      )) {
        for (final task in _read(prefs, key)) {
          referenced.addAll(task.attachments);
        }
      }
    } catch (_) {
      // A damaged account might still own images. Keep its data recoverable.
      return;
    }
    await images.clean(referenced);
  }

  Future<void> discardDraft(Iterable<String> names) async {
    if (names.isEmpty) return;
    images.release(names);
    try {
      await withCacheLock(() async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.reload();
        await _clean(prefs);
      });
    } catch (_) {
      // Retry abandoned copies on resume.
    }
  }

  Future<void> sync() async {
    try {
      await _update();
    } catch (_) {
      // Never show or publish the last account's data after a read failure.
      _loaded = session;
      _items = const [];
      _failed = true;
      notifyListeners();
      await publish(const []);
    }
  }

  // Attachments are device-local. Never accept file names from the network.
  List<Map<String,dynamic>> cloudItems() => [
    for (final item in items) {...item.toJson(), 'images': <String>[], 'documents': <String>[]},
  ];

  Future<void> restoreCloud(TaskSession owner, List incoming, String before) =>
      _update(owner: owner, change: (list) {
        final current = [for(final t in list) {...t.toJson(),'images':[],'documents':[]}];
        if(jsonEncode(current)!=before) throw StateError('待办已变化');
        final byId={for(final t in list)t.id:t};
        final seen=<String>{};
        final restored=<TaskItem>[];
        for(final item in incoming.cast<Map<String,dynamic>>()){
          final id=item['id'] as String;
          if(!seen.add(id))throw const FormatException('重复待办');
          restored.add(TaskItem.fromJson({...item,'images':byId[id]?.images??[], 'documents':byId[id]?.documents??[]}));
        }
        if(list.any((t)=>t.attachments.isNotEmpty&&!seen.contains(t.id))){
          throw StateError('待办含本机附件，请先手动处理');
        }
        list..clear()..addAll(restored);
      });

  Future<void> save(TaskSession owner, TaskItem item, {TaskItem? original}) {
    return _update(
      owner: owner,
      original: original,
      change: (list) {
        if ((original != null && original.id != item.id) ||
            list.any((e) => e.id == item.id) ||
            item.images.any((name) => !TaskImages.valid(name)) ||
            item.documents.any((name) => !TaskImages.validDocument(name))) {
          throw StateError('待办数据无效');
        }
        list.add(item);
      },
    );
  }

  Future<void> delete(TaskSession owner, TaskItem original) =>
      _update(owner: owner, original: original, change: (_) {});

  Future<void> postpone(TaskSession owner, TaskItem original, DateTime due) =>
      save(owner, original.postponed(due), original: original);

  Future<void> toggle(TaskSession owner, TaskItem original) async {
    late TaskItem completed;
    await _update(
      owner: owner,
      original: original,
      change: (list) {
        completed = original.occurrence(
          completed: original.done ? null : clock(),
        );
        list.add(completed);
        if (original.weekly) list.add(original.nextWeek());
      },
    );
    if (owner == session && !original.done) {
      try {
        // Archive IDs survive reopening. The active weekly ID is reused.
        await rewardTask(settings, completed.occurrence());
      } catch (_) {
        // The task was already committed. Reward failures are independent.
      }
    }
  }

  // Serialize reads, writes and projection with account changes. Check both
  // the editor's session and the original version to prevent stale/double taps.
  Future<void> _update({
    TaskSession? owner,
    TaskItem? original,
    void Function(List<TaskItem>)? change,
  }) => withCacheLock(() async {
    final current = session;
    if (owner != null && (owner != current || current.key.isEmpty)) {
      throw StateError('账号已变化');
    }
    if (_loaded != null &&
        _loaded!.key != current.key &&
        current.key.isNotEmpty) {
      await publish(const []);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final list = _read(prefs, current.key);
    if (original != null) {
      final index = list.indexWhere((task) => task.id == original.id);
      if (index < 0 || jsonEncode(list[index]) != jsonEncode(original)) {
        throw StateError('待办已更新');
      }
      list.removeAt(index);
    }
    change?.call(list);
    var changed = change != null;
    final now = clock();
    // Leave an overdue occurrence actionable. Once another week falls due,
    // detach the missed one from the recurring series.
    for (var i = 0; i < list.length; i++) {
      var task = list[i];
      if (!task.weekly) continue;
      while (task.due.isBefore(now)) {
        final next = task.nextWeek();
        if (next.due.isAfter(now)) break;
        list.add(task.occurrence());
        list[i] = task = next;
        changed = true;
      }
    }
    list.sort((a, b) {
      if (a.done != b.done) return a.done ? 1 : -1;
      final order = a.done
          ? b.completedAt!.compareTo(a.completedAt!)
          : a.due.compareTo(b.due);
      if (order != 0) return order;
      final priority = b.priority.index.compareTo(a.priority.index);
      return priority == 0 ? a.id.compareTo(b.id) : priority;
    });
    if (changed && !await prefs.setString(current.key, jsonEncode(list))) {
      throw StateError('保存失败');
    }
    _items = List.unmodifiable(list);
    _loaded = current;
    _failed = false;
    notifyListeners();
    await publish([
      for (final task in list)
        if (!task.done) task.projection(),
    ]);
    if (change == null || original?.attachments.isNotEmpty == true) {
      await _clean(prefs);
    }
  });
}
