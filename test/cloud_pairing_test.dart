import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/features/desktop/windows_sync.dart';

void main() {
  test('Windows 可用完整配对码绑定同一份备份，也可用首台邀请码', () {
    final key = randomKey();
    final read = randomKey();
    final write = randomKey();
    final shared = fullPairing('$key.$read.$write');
    expect(shared, [key, read, write]);
    expect(fullPairing(' $key.$read.$write '), [key, read, write]);

    expect(windowsInvite(key), isTrue);
    expect(windowsInvite('$key.$read.$write'), isFalse);
    expect(fullPairing(key), isNull);
    expect(fullPairing('$key.$read'), isNull);
    expect(fullPairing('$key.$read.不是配对码'), isNull);
    expect(fullPairing('$key..$write'), isNull);
  });
}
