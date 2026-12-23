import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/app_version.dart';
import 'package:newclass/data/schedule_api.dart';

void main() {
  test('可见版本号与 pubspec 一致：第 N 版 = 1.0.N+N', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final match = RegExp(r'^version:\s*(\S+)', multiLine: true)
        .firstMatch(pubspec);
    expect(match, isNotNull);
    expect(match!.group(1),
        '${AppVersion.displayName}+${AppVersion.buildNumber}');
    expect(AppVersion.displayName, '1.0.${AppVersion.buildNumber}');
    expect(AppVersion.diagTag, 'v${AppVersion.displayName}');
    expect(kSyncDiagBuild, AppVersion.diagTag);
  });
}
