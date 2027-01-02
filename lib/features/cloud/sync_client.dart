import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// Only used for HTTPS cloud traffic. The campus client has its own routing.
String? windowsSyncProxy(String output) {
  String? setting(String key) => RegExp(
    '^\\s*$key'
    r'\s+REG_\w+\s+([^\r\n]+)',
    caseSensitive: false,
    multiLine: true,
  ).firstMatch(output)?.group(1)?.trim();
  if (!const {'0x1', '1'}.contains(setting('ProxyEnable'))) return null;
  final source = setting('ProxyServer');
  if (source == null) return null;
  final proxy = source.contains('=')
      ? source
            .split(';')
            .map((p) => p.trim())
            .where((p) => p.toLowerCase().startsWith('https='))
            .firstOrNull
            ?.substring(6)
      : source;
  if (proxy == null ||
      !RegExp(r'^[A-Za-z0-9._-]+:[0-9]{1,5}$').hasMatch(proxy)) {
    return null;
  }
  final port = int.parse(proxy.split(':').last);
  return port > 0 && port <= 65535 ? proxy : null;
}

Future<http.Client> createSyncClient(Uri endpoint) async {
  if (!Platform.isWindows ||
      endpoint.scheme != 'https' ||
      endpoint.host == 'localhost' ||
      endpoint.host == '127.0.0.1') {
    return http.Client();
  }
  final inner = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  final env = Platform.environment;
  if (env.containsKey('HTTPS_PROXY') || env.containsKey('NO_PROXY')) {
    inner.findProxy = HttpClient.findProxyFromEnvironment;
    return IOClient(inner);
  }
  try {
    final reg = '${env["SystemRoot"]}\\System32\\reg.exe';
    const key =
        r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings';
    Future<String> get(String name) async {
      final result = await Process.run(
        reg,
        ['query', key, '/v', name],
        stdoutEncoding: latin1,
        stderrEncoding: latin1,
      ).timeout(const Duration(seconds: 3));
      return result.exitCode == 0 ? result.stdout as String : '';
    }

    final values = await Future.wait(
      ['ProxyEnable', 'ProxyServer', 'ProxyOverride'].map(get),
    );
    final proxy = windowsSyncProxy(values.join('\n'));
    final bypass = values.last.split('REG_SZ').last.trim().split(';').any((
      rule,
    ) {
      if (rule.trim().isEmpty) return false;
      final pattern = rule.trim().split('*').map(RegExp.escape).join('.*');
      return RegExp(
        '^$pattern\$',
        caseSensitive: false,
      ).hasMatch(endpoint.host);
    });
    if (proxy != null && !bypass) {
      inner.findProxy = (uri) =>
          uri.origin == endpoint.origin ? 'PROXY $proxy' : 'DIRECT';
    }
  } on ProcessException {
    // Keep the default connection policy if the system setting isn't readable.
  } on TimeoutException {
    // Never delay the login screen for an unavailable proxy setting.
  }
  return IOClient(inner);
}
