import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' as hashes;
import 'package:cryptography/cryptography.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../../core/schedule/web_rows.dart';
import '../../core/storage/settings_store.dart';

final _part = RegExp(r'^[A-Za-z0-9+/]{43}=$');
String _secret() {
  final rng = Random.secure();
  return base64Encode(List.generate(32, (_) => rng.nextInt(256)));
}

String cloudHash(String value) =>
    base64Encode(hashes.sha256.convert(utf8.encode(value)).bytes);
bool validPart(String value) =>
    _part.hasMatch(value) && base64Encode(base64Decode(value)) == value;
String pairingFrom(String input) {
  if (validPart(input)) return '${_secret()}.${_secret()}.$input';
  final parts = input.split('.');
  if (parts.length != 3 || !parts.every(validPart)) {
    throw const FormatException('请使用写入邀请码或完整配对码');
  }
  return input;
}

Future<String> webSeal(Object data, String key) async {
  final box = await AesGcm.with256bits().encrypt(
    utf8.encode(jsonEncode(data)),
    secretKey: SecretKey(base64Decode(key)),
  );
  return '${base64Encode(box.nonce)}.${base64Encode([...box.cipherText, ...box.mac.bytes])}';
}

({String key, int expires, String token}) parseLink(String input) {
  final p = input.split('.');
  if (p.length != 3 || p.first != 'cuc-login' || !validPart(p.last)) {
    throw const FormatException('请扫描网页上的教务登录码');
  }
  final expires = int.tryParse(p[1]) ?? 0;
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  if (expires <= now || expires > now + 150) {
    throw const FormatException('登录码已过期，请在网页上重新打开');
  }
  return (key: p.last, expires: expires, token: cloudHash(p.last));
}

class CloudProblem implements Exception {
  const CloudProblem(this.message, {this.retry = false});
  final String message;
  final bool retry;
}

class CloudSync extends ChangeNotifier with WidgetsBindingObserver {
  CloudSync._();
  static final instance = CloudSync._();
  static const _storage = FlutterSecureStorage();
  static const _base = 'https://cuc-schedule-50609538.pages.dev';
  SettingsStore? _store;
  String _owner = '', _code = '', _last = '', _when = '';
  int _epoch = 0;
  bool _auto = false, _busy = false, _pending = false;
  Timer? _timer;
  String status = '未绑定';
  bool get enabled => _auto;
  bool get busy => _busy;
  bool get bound =>
      _code.isNotEmpty && _owner.isNotEmpty && _owner == _store?.studentOwner;
  String get code => bound ? _code : '';
  String get lastTime => _when;
  String get _key => 'web.cloud.v1.$_owner';
  bool _current(int epoch) =>
      epoch == _epoch && _owner == _store?.studentOwner && _owner.isNotEmpty;

  void attach(SettingsStore store) {
    if (_store != null) return;
    _store = store;
    store.addListener(_change);
    WidgetsBinding.instance.addObserver(this);
    _change();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _change();
  }

  void _change() {
    final id = _store!.studentOwner;
    _timer?.cancel();
    if (id != _owner) {
      _owner = id;
      _code = _last = _when = '';
      _auto = false;
      _pending = false;
      _epoch++;
      status = id.isEmpty ? '请先设置教务账号' : '正在读取配对状态';
      notifyListeners();
      if (id.isNotEmpty) unawaited(_load(_epoch));
    } else if (_auto && bound) {
      _timer = Timer(const Duration(seconds: 3), () => sync());
    }
  }

  Future<void> _load(int epoch) async {
    try {
      final raw = await _storage.read(key: _key);
      if (!_current(epoch)) return;
      if (raw != null) {
        final d = jsonDecode(raw);
        final saved = d['code'] as String;
        if (saved.split('.').length != 3) throw const FormatException();
        _code = pairingFrom(saved);
        _last = d['hash'] ?? '';
        _when = d['time'] ?? '';
        _auto = d['auto'] == true;
      }
      status = bound ? (_auto ? '自动备份已开启' : '自动备份已暂停') : '未绑定';
      if (_auto) _change();
    } catch (_) {
      if (_current(epoch)) status = '无法读取配对信息，请检查安全存储';
    }
    notifyListeners();
  }

  Future<void> _save() => _storage.write(
    key: _key,
    value: jsonEncode({
      'code': _code,
      'hash': _last,
      'time': _when,
      'auto': _auto,
    }),
  );
  Future<void> bind(String value) async {
    if (_busy || _owner.isEmpty || bound || _store?.schedule == null) {
      throw const CloudProblem('请先登录教务并同步课表');
    }
    final code = pairingFrom(value.trim());
    final epoch = ++_epoch;
    _code = code;
    _auto = true;
    _last = _when = '';
    try {
      await _save();
    } catch (_) {
      if (_current(epoch)) {
        _code = '';
        _auto = false;
      }
      throw const CloudProblem('安全存储写入失败');
    }
    if (_current(epoch)) await sync(force: true);
  }

  Future<void> setEnabled(bool value) async {
    if (!bound || _busy) return;
    _timer?.cancel();
    _auto = value;
    await _save();
    status = value ? '自动备份已开启' : '自动备份已暂停';
    notifyListeners();
    if (value) _change();
  }

  Future<void> disconnect() async {
    if (!bound || _busy) return;
    final epoch = ++_epoch;
    _timer?.cancel();
    await _storage.delete(key: _key);
    if (!_current(epoch)) return;
    _code = _when = _last = '';
    _auto = false;
    status = '已解除本机绑定';
    notifyListeners();
  }

  Future<void> _post(
    String route,
    String auth,
    Map<String, Object> data,
  ) async {
    final client = http.Client();
    final id = _secret().substring(0, 12);
    try {
      final req = http.Request('POST', Uri.parse('$_base/$route'))
        ..followRedirects = false
        ..headers.addAll({
          'Authorization': 'Bearer $auth',
          'Content-Type': 'application/json',
          'X-Request-Id': id,
        })
        ..body = jsonEncode(data);
      final response = await client
          .send(req)
          .timeout(const Duration(seconds: 18));
      final s = response.statusCode;
      if (s == 201) return;
      final ref = response.headers['x-request-id'] ?? id;
      debugPrint('cloud $route HTTP $s request $ref');
      if (s == 429) throw const CloudProblem('操作过于频繁，请一分钟后再试', retry: true);
      if (s == 403) throw const CloudProblem('邀请码已绑定或权限无效，请使用完整配对码');
      if (s == 413) throw const CloudProblem('数据超过上传限制');
      if (s == 409 || s == 400) throw const CloudProblem('请求无效或登录码已使用，请重新生成');
      throw CloudProblem('云服务暂不可用（$s）', retry: s >= 500 || s == 408);
    } on CloudProblem {
      rethrow;
    } catch (e) {
      debugPrint('cloud $route ${e.runtimeType} request $id');
      throw const CloudProblem('云端连接失败，请检查网络', retry: true);
    } finally {
      client.close();
    }
  }

  Future<void> sync({bool force = false, int attempt = 0}) async {
    if (!bound || (!force && !_auto)) return;
    if (_busy) {
      _pending = true;
      return;
    }
    final epoch = _epoch;
    final store = _store!;
    final schedule = store.schedule;
    if (schedule == null) return;
    _busy = true;
    notifyListeners();
    try {
      final rows = webRows(schedule, store.semesterStart);
      final hash = cloudHash(jsonEncode(rows));
      if (!force && hash == _last) {
        status = '课表已是最新';
        return;
      }
      status = '正在加密上传…';
      notifyListeners();
      final p = _code.split('.');
      final box = await webSeal(rows, p.first);
      if (!_current(epoch) || !identical(schedule, store.schedule)) return;
      await _post('publish', p.last, {'read': p[1], 'box': box});
      if (!_current(epoch)) return;
      _last = hash;
      _when = DateTime.now().toString().substring(0, 16);
      status = '备份成功';
      await _save();
    } on CloudProblem catch (e) {
      if (!_current(epoch)) return;
      status = e.message;
      if (e.retry && _auto && attempt < 2) {
        _timer?.cancel();
        _timer = Timer(
          Duration(seconds: 65 * (attempt + 1)),
          () => sync(attempt: attempt + 1),
        );
        status += '，稍后自动重试';
      }
    } on FormatException catch (e) {
      if (_current(epoch)) status = e.message;
    } catch (_) {
      if (_current(epoch)) status = '备份状态保存失败，请重新检查';
    } finally {
      _busy = false;
      notifyListeners();
      if (_pending) {
        _pending = false;
        _change();
      }
    }
  }

  Future<void> authorize(String input) async {
    final link = parseLink(input);
    if (!bound || _busy || _last.isEmpty) throw const CloudProblem('请先完成一次备份');
    final epoch = _epoch;
    final p = _code.split('.');
    final box = await webSeal('${p.first}.${p[1]}', link.key);
    if (!_current(epoch)) return;
    await _post('pair', p.last, {
      'expires': link.expires,
      'token': link.token,
      'read': p[1],
      'box': box,
    });
  }
}
