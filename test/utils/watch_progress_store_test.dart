import 'dart:io';

import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// `GStorage.watchProgress` 的账号维度读写（AUDIT 2026-12-10 §1.3 P2）。
///
/// 用真实 Hive 箱驱动生产代码 [WatchProgressStore]（箱由测试注入），
/// 不在测试里重写键逻辑。
///
/// 阴性对照（改回旧实现 → 本文件变红）：
/// - `WatchProgressStore.save` 写裸 `'$cid'` 键：第二组「不同 mid 不互覆」红；
/// - `WatchProgressStore.read` 忽略 mid（读裸 cid）：第一组「登录态不回落旧键」红；
/// - `WatchProgressStore.delete` 删裸 cid 键：第三组「只删本账号」红；
/// - 任一调用点回退成 `watchProgress.put(cid.toString(), …)`：最后一条接线断言红。
void main() {
  late Directory tempDir;
  late Box<int> box;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-lane-s-wp-');
    Hive.init(tempDir.path);
    box = await Hive.openBox<int>('watchProgress');
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  setUp(() async {
    await box.clear();
  });

  test('旧键（升级前数据）只在匿名态可读，登录态不回落', () async {
    // 升级前写入的数据：只有 cid
    await box.put('222', 5000);

    expect(WatchProgressStore.read(box, mid: 0, cid: 222), 5000);
    expect(
      WatchProgressStore.read(box, mid: 111, cid: 222),
      isNull,
      reason: '登录态回落旧键会让后登录的账号看到前一个账号的进度',
    );
  });

  test('不同 mid 不互覆，匿名写入也不动登录态数据', () async {
    await WatchProgressStore.save(box, mid: 111, cid: 222, progress: 1000);
    await WatchProgressStore.save(box, mid: 333, cid: 222, progress: 2000);
    await WatchProgressStore.save(box, mid: 0, cid: 222, progress: 3000);

    expect(WatchProgressStore.read(box, mid: 111, cid: 222), 1000);
    expect(WatchProgressStore.read(box, mid: 333, cid: 222), 2000);
    expect(WatchProgressStore.read(box, mid: 0, cid: 222), 3000);
    expect(box.length, 3);
  });

  test('删除只作用于本账号，其他账号与旧键数据都保留', () async {
    await box.put('222', 5000); // 旧键
    await WatchProgressStore.save(box, mid: 111, cid: 222, progress: 1000);
    await WatchProgressStore.save(box, mid: 333, cid: 222, progress: 2000);

    await WatchProgressStore.delete(box, mid: 111, cids: [222]);

    expect(WatchProgressStore.read(box, mid: 111, cid: 222), isNull);
    expect(WatchProgressStore.read(box, mid: 333, cid: 222), 2000);
    expect(box.get('222'), 5000, reason: '不删用户既有数据');
  });

  test('批量删除按 mid 展开键', () async {
    await WatchProgressStore.save(box, mid: 111, cid: 1, progress: 10);
    await WatchProgressStore.save(box, mid: 111, cid: 2, progress: 20);
    await WatchProgressStore.save(box, mid: 333, cid: 1, progress: 30);

    await WatchProgressStore.delete(box, mid: 111, cids: [1, 2]);

    expect(box.containsKey('111_1'), isFalse);
    expect(box.containsKey('111_2'), isFalse);
    expect(box.get('333_1'), 30);
  });

  test('生产读写点都走 WatchProgressStore（不许裸 cid 键回流）', () {
    final files = [
      'lib/pages/video/controller.dart',
      for (final entity in Directory(
        'lib/pages/download',
      ).listSync(recursive: true))
        if (entity is File && entity.path.endsWith('.dart')) entity.path,
    ];
    final rawKeyUse = RegExp(
      r'watchProgress\s*\.\s*(put|get|delete|deleteAll)\(\s*'
      r'[\w.?!]*cid[\w.?!]*\.toString\(\)',
    );
    final offenders = [
      for (final path in files)
        if (rawKeyUse.hasMatch(File(path).readAsStringSync())) path,
    ];
    expect(files.length, greaterThan(8));
    expect(offenders, isEmpty, reason: '裸 cid 键会跨账号覆盖进度');
  });
}
