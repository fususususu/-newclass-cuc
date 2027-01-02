import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' as hash;
import 'package:cryptography/cryptography.dart';
import 'package:newclass/data/schedule_api.dart';
import 'package:newclass/core/schedule/web_rows.dart';

String randomKey() => base64Encode(List.generate(32, (_) => rng.nextInt(256)));
final rng = Random.secure();
final _pairPart = RegExp(r'^[A-Za-z0-9+/]{43}=$');

/// 完整配对码为“加密密钥.只读码.写入凭证”三段；多台设备共用同一份备份。
/// 只接受单段写入邀请码时，本机生成新的配对材料。
List<String>? fullPairing(String input) {
  final parts = input.trim().split('.');
  if (parts.length != 3 || !parts.every(_pairPart.hasMatch)) return null;
  return parts;
}

bool windowsInvite(String input) => _pairPart.hasMatch(input.trim());

String digest(String s) =>
    base64Encode(hash.sha256.convert(utf8.encode(s)).bytes);
Future<String> encrypt(Object data, String key) async {
  final box = await AesGcm.with256bits().encrypt(
    utf8.encode(jsonEncode(data)),
    secretKey: SecretKey(base64Decode(key)),
  );
  return '${base64Encode(box.nonce)}.${base64Encode([...box.cipherText, ...box.mac.bytes])}';
}

// Only pairing material and the last uploaded content digest persist. No school session.
const _vault = r'''
$ErrorActionPreference='Stop'
$env:PSModulePath=Join-Path $PSHOME Modules
$dir=Join-Path $env:LOCALAPPDATA 'CucSchedule'
New-Item -ItemType Directory -Force $dir|Out-Null
$d=[Console]::ReadLine()|ConvertFrom-Json
function Get-ProtectedValue($file){
 [Net.NetworkCredential]::new('',(ConvertTo-SecureString (Get-Content -LiteralPath $file))).Password
}
$file=Join-Path $dir ('pc-'+$d.owner+'.dpapi')
$invite=Join-Path $dir 'pc-invite.dpapi'
if($d.op -eq 'load'){
 if(Test-Path $file){Get-ProtectedValue $file}
}elseif($d.op -eq 'save'){
 $d.data | ConvertTo-SecureString -AsPlainText -Force|ConvertFrom-SecureString|Set-Content -LiteralPath ($file+'.tmp')
 Move-Item -LiteralPath ($file+'.tmp') -Destination $file -Force
}elseif($d.op -eq 'claim'){
 if(Test-Path $invite){
   $bound=$file+'.invite'
   [IO.File]::Move($invite,$bound)
 }
 if(Test-Path ($file+'.invite')){Get-ProtectedValue ($file+'.invite')}
}
''';

class WindowsSync {
  WindowsSync(this.api, String account, this.rows)
    : studentId = RegExp(r'^[0-9]{5,20}$').hasMatch(account.trim())
          ? account.trim()
          : null,
      owner = hash.sha256.convert(utf8.encode('cuc-web-$account')).toString();
  final String session = randomKey(), owner;
  final String? studentId;
  final ScheduleApi api;
  List<Map<String, String>> rows;
  String key = '',
      read = '',
      write = '',
      last = '',
      when = '',
      message = '未启用自动同步';
  bool enabled = false, expired = false, closed = false;
  String? challenge;
  int deadline = 0;
  DateTime next = DateTime.now();
  void close() {
    closed = true;
    challenge = null;
    api.close();
  }

  Map<String, Object> status() => {
    'enabled': enabled,
    'status': message,
    'when': when,
    'expired': expired,
    'ready': enabled && last.isNotEmpty,
    'bound': key.isNotEmpty,
  };
  Future<String> vault(String op, [String data = '']) async {
    final exe =
        '${Platform.environment["SystemRoot"]}\\System32\\WindowsPowerShell\\v1.0\\powershell.exe';
    final p = await Process.start(exe, [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      _vault,
    ]);
    final out = utf8.decoder.bind(p.stdout).join();
    unawaited(p.stderr.drain<void>());
    p.stdin.writeln(jsonEncode({'op': op, 'owner': owner, 'data': data}));
    await p.stdin.close();
    final result = await p.exitCode.timeout(
      const Duration(seconds: 12),
      onTimeout: () {
        p.kill();
        return -1;
      },
    );
    if (result != 0) throw const FormatException('Windows 安全存储不可用');
    return (await out).trim();
  }

  Future<void> load() async {
    final raw = await vault('load');
    if (raw.isEmpty) return;
    final d = jsonDecode(raw);
    key = d['key'];
    read = d['read'];
    write = d['write'];
    last = d['last'];
    when = d['when'];
    enabled = d['enabled'];
    message = enabled ? '自动同步已开启' : '自动同步已暂停';
  }

  Future<void> save() async {
    await vault(
      'save',
      jsonEncode({
        'key': key,
        'read': read,
        'write': write,
        'last': last,
        'when': when,
        'enabled': enabled,
      }),
    );
  }

  Future<void> post(String path, Map<String, Object> body) async {
    final c = HttpClient()
      ..findProxy = HttpClient.findProxyFromEnvironment
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final r = await c.postUrl(
        Uri.https('cuc-schedule-50609538.pages.dev', '/$path'),
      );
      final bytes = utf8.encode(jsonEncode(body));
      r.followRedirects = false;
      r.headers.set('Authorization', 'Bearer $write');
      r.headers.contentType = ContentType.json;
      r.contentLength = bytes.length;
      r.add(bytes);
      final response = await r.close().timeout(const Duration(seconds: 18));
      final s = response.statusCode;
      if (s != 201) {
        stderr.writeln(
          'cloud $path HTTP $s id=${response.headers.value("x-request-id")}',
        );
        if (s == 429) throw const FormatException('两次上传需间隔一分钟，请稍后再试');
        if (s == 401 || s == 403) {
          if (path == 'publish' && last.isEmpty) {
            enabled = false;
            key = read = write = '';
            await save();
          }
          throw const FormatException('邀请码无效或已绑定其他设备');
        }
        if (s == 413) throw const FormatException('课表超过云端容量限制');
        if (s >= 400 && s < 500 && s != 408) {
          throw FormatException('云端拒绝请求（$s），请检查配对信息和客户端版本');
        }
        throw FormatException('云端暂时不可用（$s），请稍后再试');
      }
    } finally {
      c.close(force: true);
    }
  }

  String get contentDigest => digest(jsonEncode([studentId, rows]));
  Future<void> publish() async {
    if (!enabled || closed) return;
    // Include the label once when upgrading an existing anonymous backup.
    if (rows.isEmpty) throw const FormatException('本机课表为空，未上传');
    final value = contentDigest;
    if (value != last) {
      final box = await encrypt(rows, key);
      if (closed || !enabled) return;
      await post('publish', {
        'read': read,
        'box': box,
        'studentId': ?studentId,
      });
      if (closed) return;
      final previous = (last, when);
      last = value;
      when = DateTime.now().toString().substring(0, 16);
      try {
        await save();
      } catch (_) {
        last = previous.$1;
        when = previous.$2;
        throw const FormatException('已上传，但本机未能保存备份记录，请检查安全存储');
      }
      message = '已加密备份 ${rows.length} 次课';
    } else {
      message = '本机课表自上次上传后无变化';
    }
  }

  Future<Map<String, Object>> handle(String path, Map input) async {
    final now = DateTime.now();
    final sec = now.millisecondsSinceEpoch ~/ 1000;
    switch (path) {
      case '/enable':
        final fresh = key.isEmpty;
        if (fresh) {
          final raw = (input['invite'] as String? ?? '').trim();
          final value = raw.isEmpty ? await vault('claim') : raw;
          final shared = fullPairing(value);
          if (shared != null) {
            key = shared[0];
            read = shared[1];
            write = shared[2];
          } else if (windowsInvite(value)) {
            key = randomKey();
            read = randomKey();
            write = value;
          } else {
            throw const FormatException('请填写写入邀请码，或从已绑定设备复制的完整配对码');
          }
        }
        enabled = true;
        try {
          await save();
        } catch (_) {
          enabled = false;
          if (fresh) key = read = write = '';
          rethrow;
        }
        // A timeout can happen after the server has already bound the invite.
        // Retain the saved pairing so a retry uses the same read channel.
        await publish();
        next = now.add(const Duration(minutes: 15));
      case '/pause':
        enabled = false;
        challenge = null;
        message = '自动同步已暂停';
        await save();
      case '/sync':
        if (!enabled ||
            expired ||
            input['manual'] != true && now.isBefore(next)) {
          return status();
        }
        next = now.add(const Duration(minutes: 15));
        try {
          rows = webRows(await api.fetchSchedule(silent: true), null);
        } on ScheduleSessionExpiredException {
          expired = true;
          message = '教务登录已过期，请重新登录';
          throw FormatException(message);
        } on ScheduleException {
          message = '请检查校园网或重新登录教务，保留上次课表';
          throw FormatException(message);
        }
        await publish();
        return {...status(), 'rows': rows};
      case '/qr':
        if (!enabled || last.isEmpty) throw const FormatException('请先成功同步一次');
        challenge = randomKey();
        deadline = sec + 120;
        return {
          'url':
              'https://fususususu.github.io/-newclass-cuc/#windows=$deadline.${Uri.encodeComponent(challenge!)}',
          'deadline': deadline,
        };
      case '/cancel':
        challenge = null;
      case '/confirm':
        final code = input['code'] as String;
        final k = challenge;
        if (!enabled ||
            k == null ||
            deadline <= sec ||
            !RegExp(r'^\d{6}$').hasMatch(code)) {
          throw const FormatException('二维码过期或确认码格式错误');
        }
        challenge = null;
        await post('pair', {
          'token': digest('win:$k:$code'),
          'expires': deadline,
          'read': read,
          'box': await encrypt('$key.$read', k),
        });
        return {...status(), 'approved': true};
    }
    return status();
  }
}
