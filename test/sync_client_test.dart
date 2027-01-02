import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/features/cloud/sync_client.dart';

void main() {
  test('use only an enabled, valid HTTPS proxy', () {
    String? read(String value, {bool on = true}) => windowsSyncProxy(
      '  ProxyEnable REG_DWORD 0x${on ? 1 : 0}\r\n  ProxyServer    REG_SZ    $value\r\n',
    );
    expect(read('127.0.0.1:7890'), '127.0.0.1:7890');
    expect(read('http=proxy:81;https=localhost:7890'), 'localhost:7890');
    expect(read('http=proxy:81'), isNull);
    expect(read('a:0'), isNull);
    expect(read('a:65536'), isNull);
    expect(read('127.0.0.1:7890', on: false), isNull);
    expect(read('malformed; DIRECT'), isNull);
  });
}
