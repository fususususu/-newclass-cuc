part of 'update_service.dart';

class IOSReleaseAsset {
  const IOSReleaseAsset._(this.name, this.size, this.sha256);

  static const standardName = 'newclass-unsigned.ipa';
  static const extendedName = 'newclass-extended-unsigned.ipa';

  final String name;
  final int size;
  final String sha256;

  factory IOSReleaseAsset.fromJson(Map<String, dynamic> json) {
    final name = json['name'];
    final size = json['size'];
    final hash = json['sha256'];
    if (name is! String ||
        (name != standardName && name != extendedName) ||
        size is! int ||
        size <= 0 ||
        hash is! String ||
        !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(hash)) {
      throw const UpdateException('iOS 安装包信息无效');
    }
    return IOSReleaseAsset._(name, size, hash.toLowerCase());
  }
}

class IOSUpdateInfo {
  const IOSUpdateInfo._(
    this.versionName,
    this.versionCode,
    this.publishedAt,
    this.notes,
    this.standard,
    this.extended,
  );

  final String versionName;
  final int versionCode;
  final DateTime publishedAt;
  final String notes;
  final IOSReleaseAsset standard;
  final IOSReleaseAsset? extended;

  IOSReleaseAsset? assetFor(InstalledVersion current) =>
      current.extended ? extended : standard;

  bool availableFor(InstalledVersion current) =>
      versionCode > current.code && assetFor(current) != null;

  factory IOSUpdateInfo.fromJson(Map<String, dynamic> json) {
    final name = json['versionName'];
    final code = json['versionCode'];
    final published = json['publishedAt'];
    final date = published is String ? DateTime.tryParse(published) : null;
    final notes = json['notes'];
    final assets = json['assets'];
    const invalid = UpdateException('iOS 更新信息无效');
    if (name is! String ||
        name.trim().isEmpty ||
        name.length > 100 ||
        code is! int ||
        code <= 0 ||
        date == null ||
        notes is! String ||
        assets is! List ||
        assets.isEmpty ||
        assets.length > 2) {
      throw invalid;
    }
    final packages = <String, IOSReleaseAsset>{};
    for (final entry in assets) {
      if (entry is! Map<String, dynamic>) throw invalid;
      final asset = IOSReleaseAsset.fromJson(entry);
      if (packages.containsKey(asset.name)) throw invalid;
      packages[asset.name] = asset;
    }
    final standard = packages[IOSReleaseAsset.standardName];
    if (standard == null) throw invalid;
    return IOSUpdateInfo._(
      name.trim(),
      code,
      date,
      notes.trim(),
      standard,
      packages[IOSReleaseAsset.extendedName],
    );
  }
}

extension IOSUpdateService on UpdateService {
  Future<IOSUpdateInfo> fetchIOSLatest({
    UpdateRoute route = UpdateRoute.automatic,
  }) => _fetch(
    route,
    (candidate) => Uri.https(
      candidate.host,
      '/https://github.com/$appGithubOwner/$appGithubRepo/releases/download/ios-unsigned/ios.json',
    ),
    (body) => IOSUpdateInfo.fromJson(jsonDecode(body) as Map<String, dynamic>),
  );

  Future<String> fetchIOSHistory({
    UpdateRoute route = UpdateRoute.automatic,
  }) => _fetch(
    route,
    (candidate) => Uri.https(
      candidate.host,
      '/https://raw.githubusercontent.com/$appGithubOwner/$appGithubRepo/main/CHANGELOG.md',
    ),
    (body) {
      final heading = RegExp(r'^## \d', multiLine: true).firstMatch(body);
      return heading == null ? null : body.substring(heading.start).trim();
    },
  );

  static Future<bool> openRelease() async {
    if (!UpdateService.updatesEnabled) return false;
    if (!AppVersion.isIOS) return false;
    try {
      return await UpdateService._channel.invokeMethod<bool>(
            'openIOSRelease',
          ) ==
          true;
    } catch (_) {
      return false;
    }
  }
}
