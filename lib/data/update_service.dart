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
  direct('github.com'),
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

  Uri asset(String file, {String? version}) {
    final path = version == null ? 'latest/download' : 'download/v$version';
    final url = '$appGithubUpdatesUrl/$path/$file';
    final server = candidates.first.host;
    return server == 'github.com' ? Uri.parse(url) : Uri.https(server, '/$url');
  }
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

  String get downloadUrl =>
      UpdateRoute.automatic.asset(apk, version: versionName).toString();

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

  // Only GitHub supplies release metadata. Download mirrors never supply hashes.
  Future<String> _read(Uri url, Future<void> abort) async {
    final request = http.AbortableRequest('GET', url, abortTrigger: abort)
      ..followRedirects = false
      ..headers.addAll({
        'Accept': url.host == 'api.github.com'
            ? 'application/vnd.github+json'
            : 'text/plain',
        'User-Agent': 'xiehe-campus',
        'Cache-Control': 'no-cache',
      });
    final response = await _client.send(request);
    final status = response.statusCode;
    if (status != 200) {
      await response.stream.listen(null).cancel();
      final id = response.headers['x-github-request-id'] ?? 'unknown';
      debugPrint('GitHub update HTTP $status request=$id');
      if (status == 429 || status == 403) {
        throw const UpdateException('GitHub 暂时限制访问，请稍后再试');
      }
      if (status >= 500 && status <= 599) {
        throw http.ClientException('HTTP $status request=$id');
      }
      throw UpdateException('无法读取 GitHub 发布信息（HTTP $status）');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > _maxMetadata) {
        throw const UpdateException('发布信息过大');
      }
      bytes.add(chunk);
    }
    return utf8.decode(bytes.takeBytes());
  }

  Future<String> _get(Uri uri) async {
    for (var attempt = 0; ; attempt++) {
      final abort = Completer<void>();
      try {
        return await _read(uri, abort.future).timeout(timeout);
      } on UpdateException {
        rethrow;
      } on Exception catch (e) {
        debugPrint('GitHub update attempt ${attempt + 1}: $e');
        if (attempt >= 1 ||
            (e is! TimeoutException && e is! http.ClientException)) {
          throw const UpdateException('连接 GitHub 失败，请检查网络后重试');
        }
      } finally {
        abort.complete();
      }
      await Future<void>.delayed(const Duration(milliseconds: 600));
    }
  }

  Future<List<Map<String, dynamic>>> _releases(String requiredFile) async {
    final raw = await _get(
      Uri.https(
        'api.github.com',
        '/repos/$appGithubOwner/$appGithubRepo/releases',
        {'per_page': '30'},
      ),
    );
    const invalid = UpdateException('GitHub 发布信息不完整，暂不能更新');
    final Object? data;
    try {
      data = jsonDecode(raw);
    } on FormatException {
      throw invalid;
    }
    if (data is! List) throw invalid;
    final result = <Map<String, dynamic>>[];
    for (final item in data.whereType<Map<String, dynamic>>()) {
      if (item['draft'] != false || item['prerelease'] != false) continue;
      final tag = item['tag_name'];
      if (tag is! String || !RegExp(r'^v1\.0\.[1-9]\d{0,8}$').hasMatch(tag)) {
        continue;
      }
      final assets = item['assets'];
      if (assets is! List) continue;
      final files = <Map<String, dynamic>>[];
      for (final a in assets.whereType<Map<String, dynamic>>()) {
        final name = a['name'];
        if (name != requiredFile &&
            !(requiredFile == IOSReleaseAsset.standardName &&
                name == IOSReleaseAsset.extendedName)) {
          continue;
        }
        if (a['state'] != 'uploaded' ||
            a['browser_download_url'] !=
                '$appGithubUpdatesUrl/download/$tag/$name') {
          throw invalid;
        }
        final digest = a['digest'];
        if (digest is! String ||
            !RegExp(r'^sha256:[0-9a-fA-F]{64}$').hasMatch(digest) ||
            a['size'] is! int ||
            files.any((f) => f['name'] == name)) {
          throw invalid;
        }
        files.add({
          'name': name,
          'size': a['size'],
          'sha256': digest.substring(7),
        });
      }
      if (!files.any((a) => a['name'] == requiredFile)) continue;
      result.add({
        'versionName': tag.substring(1),
        'versionCode': int.parse(tag.split('.').last),
        'publishedAt': item['published_at'],
        'notes': item['body'] ?? '',
        'assets': files,
      });
    }
    result.sort(
      (a, b) => (b['versionCode'] as int).compareTo(a['versionCode'] as int),
    );
    if (result.isEmpty) {
      throw UpdateException(
        requiredFile.endsWith('.ipa') ? '暂未发布 iOS 安装包' : '暂未发布 Android 安装包',
      );
    }
    return result;
  }

  Future<UpdateInfo> fetchLatest({
    UpdateRoute route = UpdateRoute.automatic,
    int minimumCode = 0,
    UpdateInfo? cached,
  }) async {
    if (AppVersion.isIOS) throw const UpdateException('iOS 不支持 Android 更新');
    final releases = await _releases('newclass.apk');
    final latest = releases.first;
    final info = UpdateInfo.fromJson({
      ...latest,
      ...latest['assets'].first as Map<String, dynamic>,
      'apk': 'newclass.apk',
      'history': releases,
    });
    if (info.versionCode < minimumCode ||
        (cached != null &&
            (info.versionCode < cached.versionCode ||
                (info.versionCode == cached.versionCode &&
                    !info.samePackage(cached))))) {
      throw const UpdateException('发布版本已回退或安装包发生变化，请核对 GitHub 发布页');
    }
    return info;
  }

  Future<UpdateInfo?> check({UpdateRoute route = UpdateRoute.automatic}) async {
    final current = await currentVersion();
    final latest = await fetchLatest(route: route);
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
