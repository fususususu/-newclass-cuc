import 'dart:io';

import 'package:path_provider/path_provider.dart';

final _report = RegExp(r'^report-[0-9]+\.png$');
final _iosFolder = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

/// Only the app's disposable export copies. Never traverse the entire cache,
/// remove directories, or treat an arbitrary .part or .tmp as disposable.
Future<({int total, int expired})> temporaryExports({
  required bool ios,
  bool clearExpired = false,
  Directory? root,
  DateTime? now,
}) async {
  // Only mobile hosts have a per-app sandbox for these temporary copies.
  if (root == null && !(ios ? Platform.isIOS : Platform.isAndroid)) {
    throw UnsupportedError('没有可用的应用临时目录');
  }
  final base =
      root ?? (ios ? Directory.systemTemp : await getTemporaryDirectory());
  final cutoff = (now ?? DateTime.now()).subtract(const Duration(days: 1));
  var total = 0;
  var expired = 0;
  await for (final folder in base.list(followLinks: false)) {
    if (folder is! Directory) continue;
    final name = folder.uri.pathSegments.where((s) => s.isNotEmpty).last;
    if (ios ? !_iosFolder.hasMatch(name) : name != 'semester-reports') continue;
    await for (final file in folder.list(followLinks: false)) {
      if (file is! File) continue;
      final leaf = file.uri.pathSegments.last;
      if (ios
          ? !const {'学期回顾.png', 'newclass-diagnostics.txt'}.contains(leaf)
          : !_report.hasMatch(leaf)) {
        continue;
      }
      final stat = await file.stat();
      if (stat.type != FileSystemEntityType.file) continue;
      total += stat.size;
      if (stat.modified.millisecondsSinceEpoch <= 0 ||
          !stat.modified.isBefore(cutoff)) {
        continue;
      }
      expired += stat.size;
      if (clearExpired &&
          await FileSystemEntity.type(folder.path, followLinks: false) ==
              FileSystemEntityType.directory &&
          await FileSystemEntity.type(file.path, followLinks: false) ==
              FileSystemEntityType.file) {
        await file.delete();
      }
    }
  }
  return (total: total, expired: expired);
}
