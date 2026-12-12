import 'package:piliplusplus/utils/storage_key.dart';
import 'package:flutter_test/flutter_test.dart';

/// 跨账号隔离的键构造（AUDIT 2026-12-10 §1.3 P2）。
///
/// 规则：登录态（mid > 0）一律 `<mid>_<id>`，匿名（mid <= 0）沿用旧键 `<id>`，
/// 这样升级前写入的数据仍可读，登录后的数据不再互相覆盖。
///
/// 阴性对照（改回旧实现 → 本文件变红）：
/// - `AccountScopedKey.watchProgress` 忽略 mid（恒返回 `'$cid'`）：第一组用例红；
/// - `AccountScopedKey.reply` 忽略 mid：reply 用例红；
/// - `ReplyCache.capacityOf` 不再校验正整数：最后两组用例红。
void main() {
  group('watchProgress', () {
    test('登录态按 mid 分键，同一 cid 不同账号不互覆', () {
      final a = AccountScopedKey.watchProgress(mid: 111, cid: 222);
      final b = AccountScopedKey.watchProgress(mid: 333, cid: 222);
      expect(a, '111_222');
      expect(b, '333_222');
      expect(a, isNot(b));
    });

    test('匿名沿用旧键（升级前的数据继续可读）', () {
      expect(AccountScopedKey.watchProgress(mid: 0, cid: 222), '222');
    });
  });

  group('historyPause 快照', () {
    test('登录态与旧键分开，且不污染 Pref.historyPause 用的旧键', () {
      expect(
        AccountScopedKey.historyPause(111),
        '${LocalCacheKey.historyPause}_111',
      );
      expect(
        AccountScopedKey.historyPause(111),
        isNot(LocalCacheKey.historyPause),
      );
      expect(AccountScopedKey.historyPause(0), LocalCacheKey.historyPause);
    });
  });

  group('reply', () {
    test('登录态按 mid 分键', () {
      expect(AccountScopedKey.reply(mid: 111, id: '42'), '111_42');
      expect(AccountScopedKey.reply(mid: 0, id: '42'), '42');
    });

    test('旧键判定与归属判定', () {
      expect(AccountScopedKey.isLegacy('42'), isTrue);
      expect(AccountScopedKey.isLegacy('111_42'), isFalse);
      expect(AccountScopedKey.ownedBy('111_42', 111), isTrue);
      expect(AccountScopedKey.ownedBy('111_42', 112), isFalse);
      expect(AccountScopedKey.ownedBy('1111_42', 111), isFalse);
      // 匿名没有名下键，只能看旧键
      expect(AccountScopedKey.ownedBy('42', 0), isFalse);
    });
  });

  group('reply LRU 容量', () {
    test('缺省/非法值回落到默认上限，正整数覆盖生效', () {
      expect(ReplyCache.capacityOf(null), ReplyCache.defaultCapacity);
      expect(ReplyCache.capacityOf(0), ReplyCache.defaultCapacity);
      expect(ReplyCache.capacityOf(-5), ReplyCache.defaultCapacity);
      expect(ReplyCache.capacityOf('300'), ReplyCache.defaultCapacity);
      expect(ReplyCache.capacityOf(300), 300);
    });
  });
}
