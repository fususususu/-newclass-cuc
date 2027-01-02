import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:crypto/crypto.dart' as sha;
import 'package:cryptography/cryptography.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/storage/settings_store.dart';
import '../exams/academic_store.dart';
import '../tasks/task_store.dart';
import 'sync_engine.dart';
import 'sync_client.dart';
import 'sync_transport.dart';

// Inject a deployment endpoint at build time. Release builds without one keep v1.
const syncEndpoint = String.fromEnvironment('CUC_SYNC_ENDPOINT');

Future<SyncKeys> deriveSyncKeys(String account, String password) async {
  if (account.trim().isEmpty || password.isEmpty) {
    throw const SyncFailure('请先登录教务');
  }
  final kdf = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: 600000,
    bits: 256,
  );
  final master = await kdf.deriveKey(
    secretKey: SecretKey(utf8.encode(password)),
    nonce: utf8.encode('cuc-sync-v2:${account.trim()}'),
  );
  final hmac = sha.Hmac(sha.sha256, await master.extractBytes());
  String derive(String label) =>
      base64Encode(hmac.convert(utf8.encode(label)).bytes);
  return SyncKeys(derive('access-v2'), derive('encryption-v2'));
}

Future<SyncKeys> _derive(String account, String password) =>
    Isolate.run(() => deriveSyncKeys(account, password));

class AccountSync extends ChangeNotifier with WidgetsBindingObserver {
  static final instance = AccountSync();
  AccountSync({this.endpoint = syncEndpoint});
  final String endpoint;
  SyncEngine? engine;
  String status = '教务登录并取课成功后自动同步';
  Timer? _delay, _poll;
  int _epoch = 0;
  bool _starting = false;
  bool _blocked = false;
  SettingsStore? _source;
  AcademicStore? _exams;
  int? _revision;
  void attach(SettingsStore store, AcademicStore exams) {
    if (endpoint.isEmpty) return;
    detach();
    _source = store;
    _exams = exams;
    WidgetsBinding.instance.addObserver(this);
    store.addListener(changed);
    TaskStore.of(store).addListener(changed);
    exams.addListener(changed);
    _poll = Timer.periodic(const Duration(minutes: 3), (_) {
      if (!_blocked) refresh();
    });
    changed();
  }

  void detach() {
    _source?.removeListener(changed);
    if (_source != null) TaskStore.of(_source!).removeListener(changed);
    _exams?.removeListener(changed);
    WidgetsBinding.instance.removeObserver(this);
    _source = null;
    _exams = null;
    _revision = null;
    _delay?.cancel();
    _poll?.cancel();
    _reset();
  }

  void _reset() {
    _epoch++;
    _starting = false;
    _blocked = false;
    engine?.removeListener(notifyListeners);
    engine?.dispose();
    engine = null;
    status = '教务登录并取课成功后自动同步';
  }

  void changed() {
    final s = _source;
    if (s == null) return;
    if (s.revision != _revision || s.passwordRejected) {
      _reset();
      _revision = s.revision;
      notifyListeners();
    }
    _delay?.cancel();
    if (!_blocked &&
        s.cloudLoginVerified &&
        s.schedule != null &&
        !s.passwordRejected) {
      _delay = Timer(const Duration(seconds: 2), refresh);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) changed();
  }

  Future<void> refresh() async {
    final store = _source;
    if (store == null ||
        !store.cloudLoginVerified ||
        store.schedule == null ||
        store.passwordRejected) {
      return;
    }
    if (engine != null) return engine!.sync();
    if (_starting) return;
    final epoch = _epoch;
    _starting = true;
    status = '正在关联教务账号…';
    notifyListeners();
    SyncTransport? transport;
    try {
      final keys = await _derive(store.account, store.password);
      final prefs = await SharedPreferences.getInstance();
      if (epoch != _epoch || !store.cloudLoginVerified) return;
      final key = 'sync2.device.${store.studentOwner}';
      final device = prefs.getString(key) ?? newDeviceId();
      if (!await prefs.setString(key, device)) {
        throw const SyncFailure('设备标识保存失败');
      }
      if (epoch != _epoch) return;
      final address = Uri.parse(endpoint);
      final client = await createSyncClient(address);
      if (epoch != _epoch || !store.cloudLoginVerified) {
        client.close();
        return;
      }
      transport = SyncTransport(
        address,
        keys,
        device,
        defaultTargetPlatform.name,
        client: client,
      );
      final result = await transport.register();
      if (epoch != _epoch) return;
      final value = SyncEngine(store, _exams!, transport, prefs);
      value.devices = (result['devices'] as List).cast<Document>();
      value.addListener(notifyListeners);
      engine = value;
      transport = null;
      status = '已关联本机教务账号';
      await value.sync();
    } on SyncFailure catch (e) {
      if (epoch == _epoch) {
        status = e.message;
        _blocked =
            e.status >= 400 &&
            e.status < 500 &&
            e.status != 408 &&
            e.status != 429;
      }
    } catch (e) {
      if (epoch == _epoch) status = '连接未完成，已保留本机数据（${e.runtimeType}）';
    } finally {
      transport?.close();
      if (epoch == _epoch) {
        _starting = false;
        notifyListeners();
      }
    }
  }
}
