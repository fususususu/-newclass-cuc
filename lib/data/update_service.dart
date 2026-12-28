import 'dart:typed_data';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../core/app_links.dart';
import '../core/app_version.dart';

export '../core/app_version.dart' show InstalledVersion;

part 'ios_update_service.dart';

class UpdateException implements Exception {
  const UpdateException(this.message);

  final String message;

  @override
  String toString() => message;
}

class ReleaseHistoryEntry {
  const ReleaseHistoryEntry({required this.versionName, required this.notes});

  final String versionName;
  final String notes;

  factory ReleaseHistoryEntry.fromJson(Map<String, dynamic> json) {
    return ReleaseHistoryEntry(
      versionName: '${json['versionName'] ?? json['version'] ?? ''}'.trim(),
      notes: '${json['notes'] ?? ''}'.trim(),
    );
  }
}

enum UpdateRoute {
  automatic(''),
  ipv4('v4.gh-proxy.org'),
  standard('gh-proxy.org'),
  ipv6('v6.gh-proxy.org'),
  cdn('cdn.gh-proxy.org');

  const UpdateRoute(this.host);
  final String host;
  String get label => this == automatic ? '自动' : host;
  Iterable<UpdateRoute> get candidates =>
      this == automatic ? values.skip(1) : [this];

  static UpdateRoute parse(String? host) =>
      values.firstWhere((route) => route.host == host, orElse: () => automatic);

  Uri asset(String file) => Uri.https(
    candidates.first.host,
    '/https://github.com/$appGithubOwner/$appGithubRepo/releases/download/latest/$file',
  );
}

class UpdateInfo {
  const UpdateInfo({
    required this.versionName,
    required this.versionCode,
    required this.apk,
    required this.sha256,
    required this.size,
    required this.notes,
    this.publishedAt,
    this.history = const [],
  });

  final String versionName;
  final int versionCode;
  final String apk;
  final String sha256;
  final int size;
  final String notes;
  final DateTime? publishedAt;
  final List<ReleaseHistoryEntry> history;

  double get sizeMb => size <= 0 ? 0 : size / (1024 * 1024);

  String get downloadUrl => UpdateRoute.automatic.asset(apk).toString();

  Map<String, dynamic> toJson() => {
    'versionName': versionName,
    'versionCode': versionCode,
    'apk': apk,
    'sha256': sha256,
    'size': size,
    'notes': notes,
    'publishedAt': publishedAt?.toIso8601String(),
    'history': [
      for (final e in history) {'versionName': e.versionName, 'notes': e.notes},
    ],
  };

  bool samePackage(UpdateInfo other) =>
      versionCode == other.versionCode &&
      versionName == other.versionName &&
      size == other.size &&
      sha256 == other.sha256;

  String get fullHistory => [
    for (final entry in _allEntries)
      '## ${entry.versionName}\n\n${entry.notes}',
  ].join('\n\n');

  List<ReleaseHistoryEntry> get _allEntries {
    final entries = [...history];
    if (notes.isNotEmpty &&
        !entries.any(
          (entry) =>
              UpdateService.compareVersionNames(
                entry.versionName,
                versionName,
              ) ==
              0,
        )) {
      entries.add(ReleaseHistoryEntry(versionName: versionName, notes: notes));
    }
    entries.sort(
      (a, b) => UpdateService.compareVersionNames(b.versionName, a.versionName),
    );
    return entries;
  }

  factory UpdateInfo.fromJson(Map<String, dynamic> json) {
    final apk = json['apk'];
    if (apk != 'newclass.apk') {
      throw const UpdateException('更新包文件名无效');
    }
    final sha = '${json['sha256'] ?? ''}'.toLowerCase();
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(sha)) {
      throw const UpdateException('更新包校验值无效');
    }
    final name = json['versionName'];
    final code = int.tryParse('${json['versionCode']}');
    if (name is! String ||
        name.trim().isEmpty ||
        name.length > 100 ||
        code == null ||
        code <= 0 ||
        code > 2147483647) {
      throw const UpdateException('更新版本号无效');
    }
    final size = int.tryParse('${json['size']}');
    if (size == null || size < 4 || size > 1024 * 1024 * 1024) {
      throw const UpdateException('安装包大小无效');
    }
    final history = <ReleaseHistoryEntry>[];
    final seenVersions = <String>{};
    final historyValue = json['history'];
    if (historyValue is List) {
      for (final item in historyValue) {
        if (item is! Map) continue;
        final entry = ReleaseHistoryEntry.fromJson(
          Map<String, dynamic>.from(item),
        );
        if (entry.versionName.isEmpty || entry.notes.isEmpty) continue;
        if (!seenVersions.add(entry.versionName)) continue;
        history.add(entry);
      }
    }
    return UpdateInfo(
      versionName: name.trim(),
      versionCode: code,
      apk: apk,
      sha256: sha,
      size: size,
      notes: '${json['notes'] ?? ''}'.trim(),
      publishedAt: DateTime.tryParse('${json['publishedAt'] ?? ''}'),
      history: history,
    );
  }

  /// Combines every release newer than [currentVersionName] up to this
  /// release. The single-release case stays unchanged so the dialog does not
  /// repeat the version already shown in its title.
  UpdateInfo forUpgradeFrom(String currentVersionName) {
    final current = currentVersionName.trim();
    if (current.isEmpty) return this;

    final newer = _allEntries.where((entry) {
      final afterCurrent = UpdateService.compareVersionNames(
        entry.versionName,
        current,
      );
      final atOrBeforeLatest = UpdateService.compareVersionNames(
        entry.versionName,
        versionName,
      );
      return afterCurrent > 0 && atOrBeforeLatest <= 0;
    }).toList();
    if (newer.isEmpty) return this;
    final combined = newer.length == 1
        ? newer.single.notes
        : newer
              .map((entry) => '## ${entry.versionName}\n\n${entry.notes}')
              .join('\n\n');
    return UpdateInfo(
      versionName: versionName,
      versionCode: versionCode,
      apk: apk,
      sha256: sha256,
      size: size,
      notes: combined,
      publishedAt: publishedAt,
      history: _allEntries,
    );
  }
}

class UpdateService {
  UpdateService({
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  }) : _client = client ?? http.Client();

  static const _channel = MethodChannel('newclass/native');
  static const _maxMetadata = 1024 * 1024;
  final http.Client _client;
  final Duration timeout;

  Future<String> _read(Uri url, Future<void> abort) async {
    final uri = url.replace(
      queryParameters: {'_t': '${DateTime.now().millisecondsSinceEpoch}'},
    );
    final request = http.AbortableRequest('GET', uri, abortTrigger: abort)
      ..followRedirects = false
      ..headers.addAll({
        'Accept': url.path.endsWith('.md') ? 'text/plain' : 'application/json',
        'Cache-Control': 'no-cache',
      });
    final response = await _client.send(request);
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (response.statusCode != 200 ||
          bytes.length + chunk.length > _maxMetadata) {
        throw const UpdateException('更新信息异常');
      }
      bytes.add(chunk);
    }
    return utf8.decode(bytes.takeBytes());
  }

  Future<UpdateInfo> fetchLatest({
    UpdateRoute route = UpdateRoute.automatic,
    int minimumCode = 0,
    UpdateInfo? cached,
  }) async {
    if (AppVersion.isIOS) throw const UpdateException('iOS 不支持 Android 更新');
    return _fetch(route, (candidate) => candidate.asset('version.json'), (
      body,
    ) {
      final info = UpdateInfo.fromJson(
        jsonDecode(body) as Map<String, dynamic>,
      );
      // A proxy may still serve the previous release after assets change.
      if (info.versionCode < minimumCode ||
          (cached != null &&
              (info.versionCode < cached.versionCode ||
                  (info.versionCode == cached.versionCode &&
                      !info.samePackage(cached))))) {
        return null;
      }
      return info;
    });
  }

  // 协和版 GitHub Releases 尚未建立，先保持禁用，避免把原版安装包当成本版；
  // 发布源建好后移除守卫即可启用自动更新，URL 已指向协和仓库。
  static const updatesEnabled = false;

  Future<T> _fetch<T extends Object>(
    UpdateRoute route,
    Uri Function(UpdateRoute) url,
    T? Function(String) parse,
  ) async {
    if (!updatesEnabled) {
      throw const UpdateException('协和版更新源尚未配置');
    }
    for (final candidate in route.candidates) {
      final abort = Completer<void>();
      try {
        final body = await _read(url(candidate), abort.future).timeout(timeout);
        final value = parse(body);
        if (value != null) return value;
      } on Object {
        // A timed-out, malformed or unavailable mirror cannot be trusted.
      } finally {
        abort.complete();
      }
    }
    throw UpdateException(
      route == UpdateRoute.automatic
          ? '四条线路均未获取到有效更新信息，请稍后重试'
          : '${route.label} 未获取到有效更新信息，请更换线路',
    );
  }

  Future<UpdateInfo?> check({UpdateRoute route = UpdateRoute.automatic}) async {
    final current = await currentVersion();
    final latest = await fetchLatest(route: route, minimumCode: current.code);
    if (!isNewer(latest.versionCode, current.code)) return null;
    return latest.forUpgradeFrom(current.name);
  }

  Future<InstalledVersion> currentVersion() async {
    try {
      if (AppVersion.isIOS) return await AppVersion.iosBundle();
      if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
        return const InstalledVersion(0, '');
      }
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'appVersion',
      );
      final codeValue = result?['code'];
      final code = codeValue is num
          ? codeValue.toInt()
          : int.tryParse('$codeValue') ?? 0;
      return InstalledVersion(code, '${result?['name'] ?? ''}'.trim());
    } catch (_) {
      throw const UpdateException('无法读取当前应用版本');
    }
  }

  static bool isNewer(int remote, int current) => remote > current;

  static int compareVersionNames(String a, String b) {
    final left = _versionParts(a);
    final right = _versionParts(b);
    if (left.isEmpty && right.isEmpty) return 0;
    if (left.isEmpty) return -1;
    if (right.isEmpty) return 1;
    final length = left.length > right.length ? left.length : right.length;
    for (var i = 0; i < length; i++) {
      final l = i < left.length ? left[i] : 0;
      final r = i < right.length ? right[i] : 0;
      if (l != r) return l.compareTo(r);
    }
    return 0;
  }

  static List<int> _versionParts(String value) {
    final match = RegExp(r'\d+(?:\.\d+)*').firstMatch(value);
    if (match == null) return const [];
    return match
        .group(0)!
        .split('.')
        .map((part) => int.tryParse(part) ?? 0)
        .toList(growable: false);
  }

  void close() => _client.close();
}
