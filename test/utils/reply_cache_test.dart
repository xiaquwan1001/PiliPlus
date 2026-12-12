import 'dart:io';
import 'dart:typed_data';

import 'package:piliplusplus/utils/storage_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// 本地「我的评论」缓存（`GStorage.reply`）的账号维度 + LRU 上限
/// （AUDIT 2026-12-10 §1.3 P2）。箱由测试注入，驱动的是生产代码 [ReplyCache]。
///
/// 阴性对照（改回旧实现 → 本文件变红）：
/// - `ReplyCache.values` 去掉 `_visible` 过滤（整箱列取）：第二组「不互覆」红；
/// - `ReplyCache.putAll` 不做 `recency.remove(key)` 去重（退化成先进先出）：
///   第三组「重写不算淘汰」红；
/// - `ReplyCache._evict` 不删箱内条目（只清顺序表）：第三/四组 `length` 断言红；
/// - `ReplyCache.clear` 整箱 `clear()`：第五组「只清本账号」红。
void main() {
  late Directory tempDir;
  late Box<Uint8List> box;
  late Box<dynamic> meta;

  Uint8List bytes(int id) => Uint8List.fromList([id]);
  List<int> ids(List<Uint8List> values) =>
      values.map((e) => e.first).toList()..sort();

  ReplyCache cacheFor(int mid, {int? capacity}) =>
      ReplyCache(box: box, meta: meta, mid: mid, capacity: capacity);

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-lane-s-reply-');
    Hive.init(tempDir.path);
    box = await Hive.openBox<Uint8List>('reply');
    meta = await Hive.openBox('localCache');
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  setUp(() async {
    await box.clear();
    await meta.clear();
  });

  test('不同 mid 不互覆：同一个 rpid 各存各的', () async {
    await cacheFor(111).put('42', bytes(1));
    await cacheFor(333).put('42', bytes(2));

    expect(cacheFor(111).values().map((e) => e.first), [1]);
    expect(cacheFor(333).values().map((e) => e.first), [2]);
    expect(box.containsKey('111_42'), isTrue);
    expect(box.containsKey('333_42'), isTrue);
  });

  test('旧键迁移读：升级前的裸 rpid 键搬到当前账号，别的账号看不到', () async {
    await box.put('117', bytes(117)); // 升级前写入（无 mid 维度）

    expect(ids(cacheFor(111).values()), [117]);
    expect(box.containsKey('111_117'), isTrue, reason: '值搬到当前账号名下');
    expect(box.containsKey('117'), isFalse, reason: '旧键不再参与读写');
    expect(cacheFor(333).values(), isEmpty, reason: '迁移后不会串到别的账号');
  });

  test('LRU：重写过的条目不会先被淘汰', () async {
    final cache = cacheFor(111, capacity: 3);
    await cache.put('1', bytes(1));
    await cache.put('2', bytes(2));
    await cache.put('3', bytes(3));
    await cache.put('1', bytes(10)); // 刷新 1 的最近使用时间（值也更新）
    await cache.put('4', bytes(4)); // 触发淘汰：最久未写的 2

    expect(ids(cache.values()), [3, 4, 10]);
    expect(box.length, 3);
    expect(box.containsKey('111_2'), isFalse);
  });

  test('容量可配：上限取构造参数，超出即淘汰最旧', () async {
    final cache = cacheFor(111, capacity: 2);
    for (final id in [1, 2, 3]) {
      await cache.put('$id', bytes(id));
    }
    expect(ids(cache.values()), [2, 3]);
    expect(box.length, 2);
  });

  test('clear 只清当前账号', () async {
    await cacheFor(111).put('1', bytes(1));
    await cacheFor(333).put('2', bytes(2));

    await cacheFor(111).clear();

    expect(cacheFor(111).values(), isEmpty);
    expect(ids(cacheFor(333).values()), [2]);
  });

  test('delete 只删本账号条目并同步淘汰顺序表', () async {
    final cache = cacheFor(111, capacity: 2);
    await cache.put('1', bytes(1));
    await cache.put('2', bytes(2));

    await cache.delete('1');
    // 顺序表里若还留着 1，这里会把新条目提前淘汰
    await cache.put('3', bytes(3));
    await cache.put('4', bytes(4));

    expect(ids(cache.values()), [3, 4]);
    expect(meta.get(ReplyCache.recencyCacheKey), isNot(contains('111_1')));
  });

  test('匿名（mid = 0）只读写旧键', () async {
    await box.put('9', bytes(9)); // 匿名既有数据

    expect(ids(cacheFor(0).values()), [9]);
    await cacheFor(0).put('10', bytes(10));

    expect(box.containsKey('10'), isTrue, reason: '匿名只写旧键');
    expect(box.containsKey('0_10'), isFalse);
    expect(ids(cacheFor(0).values()), [9, 10]);
  });
}
