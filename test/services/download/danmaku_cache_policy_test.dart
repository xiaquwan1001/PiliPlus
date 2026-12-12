import 'package:piliplusplus/services/download/resume_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('isDanmakuCacheUsable', () {
    test('0 字节 / 1 字节 → 不可用', () {
      expect(isDanmakuCacheUsable(0), isFalse);
      expect(isDanmakuCacheUsable(1), isFalse);
    });

    test('低于下限 → 不可用', () {
      expect(minDanmakuCacheBytes, greaterThan(1));
      expect(isDanmakuCacheUsable(minDanmakuCacheBytes - 1), isFalse);
    });

    test('等于下限及以上 → 可用', () {
      expect(isDanmakuCacheUsable(minDanmakuCacheBytes), isTrue);
      expect(isDanmakuCacheUsable(minDanmakuCacheBytes + 1), isTrue);
      expect(isDanmakuCacheUsable(64 * 1024), isTrue);
    });
  });
}
