import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:campus_bridge/campus_bridge.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../core/exams/academic_data.dart';
import '../core/student/student_job.dart';

/// 设置/课表每次 reload 都会读 SharedPreferences 整表。千行考表另存
/// 到应用私有目录，主线程只做轻量会话判断，解码和编码在独立 Isolate。
class AcademicCache {
  AcademicCache({this._directory, this._secret});
  Directory? _directory;
  List<int>? _secret;
  static const _secure = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.unlocked_this_device,
      synchronizable: false,
    ),
  );
  static const _keyName = 'academic.offline.match.v1';

  Future<Directory> get directory async {
    final dir = _directory ??= Directory(
      '${(await getApplicationSupportDirectory()).path}/academic-v1',
    );
    await dir.create(recursive: true);
    return dir;
  }

  Future<List<int>> localKey() async {
    if (_secret != null) return _secret!;
    return withCacheLock(() async {
      var raw = await _secure
          .read(key: _keyName)
          .timeout(const Duration(seconds: 3));
      if (raw == null) {
        final random = Random.secure();
        raw = base64Encode(List.generate(32, (_) => random.nextInt(256)));
        await _secure
            .write(key: _keyName, value: raw)
            .timeout(const Duration(seconds: 3));
      }
      final key = base64Decode(raw);
      if (key.length != 32) throw const FormatException('本机比对标记不可用');
      return _secret = key;
    });
  }

  Future<File> _file(String name) async =>
      File('${(await directory).path}/$name.json');
  String _owner(String owner) {
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(owner)) throw StateError('账号未配置');
    return 'private-$owner';
  }

  Future<AcademicCatalog> loadCatalog() async {
    final file = await _file('catalog');
    return studentJob(_readCatalog, file.path);
  }

  Future<PersonalAgenda> loadAgenda(String owner) async {
    final file = await _file(_owner(owner));
    return studentJob(_readAgenda, file.path);
  }

  Future<void> saveAgenda(String owner, PersonalAgenda agenda) async {
    final path = (await _file(_owner(owner))).path;
    final data = await studentJob(_encodeAgenda, agenda);
    await _commit(path, data);
  }

  Future<void> saveCatalog(AcademicCatalog data) async {
    final path = (await _file('catalog')).path;
    final raw = await studentJob(_encodeCatalog, data);
    await _commit(path, raw);
  }

  /// 写入失败不会破坏现有文件。重命名中间被系统回收时下次读备份。
  Future<void> _commit(String path, String raw) async {
    final temp = File('$path.${Random.secure().nextInt(1 << 30)}.tmp');
    try {
      await temp.writeAsString(raw, flush: true);
      await withCacheLock(() async {
        final dest = File(path);
        final backup = File('$path.prev');
        if (await dest.exists()) {
          if (await backup.exists()) await backup.delete();
          await dest.rename(backup.path);
        }
        await temp.rename(path);
      });
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  Future<int> stamp() async {
    final file = await _file('catalog');
    return (await file.stat()).modified.microsecondsSinceEpoch;
  }

  /// 原子领取一轮低频检查。进程被回收后租约有上限，恢复时可补查。
  Future<String?> claim(
    DateTime now, {
    required bool manual,
    Duration minimum = const Duration(hours: 6),
  }) async {
    final file = await _file('checking');
    return withCacheLock(() async {
      final old = await _checkState(file);
      final last = DateTime.tryParse(old['last'] ?? '');
      final failed = DateTime.tryParse(old['failed'] ?? '');
      final active = DateTime.tryParse(old['active'] ?? '');
      bool recent(DateTime? date, Duration duration) =>
          date != null && !date.isAfter(now) && now.difference(date) < duration;
      if (recent(active, const Duration(minutes: 3)) ||
          (!manual && (recent(last, minimum) || recent(failed, const Duration(minutes:15))))) {
        return null;
      }
      final id =
          '${now.microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 30)}';
      await file.writeAsString(
        jsonEncode({...old, 'id': id, 'active': now.toIso8601String()}),
        flush: true,
      );
      return id;
    });
  }

  Future<void> release(
    String lease,
    DateTime now, {
    required bool success,
    bool targeted = false,
  }) async {
    final file = await _file('checking');
    await withCacheLock(() async {
      final current = await _checkState(file);
      if (current['id'] != lease) return;
      // 失败后给网络留出 15 分钟恢复期，禁止前台事件触发零间隔重试。
      // 单篇详情检查不能占用教务总表的定期检查窗口。
      final state = targeted ? <String,dynamic>{'last':current['last'],'failed':current['failed']} :
        <String,dynamic>{if(success)'last':now.toIso8601String() else 'failed':now.toIso8601String()};
      await file.writeAsString(
        jsonEncode(state),
        flush: true,
      );
    });
  }

  Future<Map<String, dynamic>> _checkState(File file) async {
    try {
      return jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }
}

String _encodeCatalog(AcademicCatalog value) => jsonEncode(value.toJson());
String _encodeAgenda(PersonalAgenda value) => jsonEncode(value.toJson());
AcademicCatalog _readCatalog(String path) =>
    _read(path, AcademicCatalog.fromJson, const AcademicCatalog());
PersonalAgenda _readAgenda(String path) =>
    _read(path, PersonalAgenda.fromJson, const PersonalAgenda());

T _read<T>(String path, T Function(Map<String, dynamic>) convert, T empty) {
  var present = false;
  for (final file in [File(path), File('$path.prev')]) {
    if (!file.existsSync()) continue;
    present = true;
    try {
      if (file.lengthSync() > 32 * 1024 * 1024) continue;
      return convert(
        jsonDecode(file.readAsStringSync()) as Map<String, dynamic>,
      );
    } catch (_) {
      continue;
    }
  }
  if (present) throw const FormatException('本地数据暂不可用');
  return empty;
}
