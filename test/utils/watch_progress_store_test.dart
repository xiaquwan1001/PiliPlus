import 'dart:io';

import 'package:piliplusplus/utils/storage_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// `GStorage.watchProgress` 的账号维度读写（AUDIT 2026-12-10 §1.3 P2）。
///
/// 用真实 Hive 箱驱动生产代码 [WatchProgressStore]（箱由测试注入），
/// 不在测试里重写键逻辑。
///
/// 阴性对照（改回旧实现 → 本文件变红）：
/// - `WatchProgressStore.save` 写裸 `'$cid'` 键：第二组「不同 mid 不互覆」红；
/// - `WatchProgressStore.read` 去掉旧键 adopt：第一组「升级后进度不归零」红；
/// - `WatchProgressStore.read` 不判 scoped 直接读旧键（放弃隔离）：第一组
///   「adopt 只搬一次 / 已有 scoped 值不被旧键覆盖」红；
/// - `WatchProgressStore.read` 命中失败时无脑建键：第一组「旧键不存在→不建空值」红；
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

  test('旧键（升级前的下载进度）搬到当前 mid 名下，升级后不归零', () async {
    // 升级前写入的数据：只有 cid
    await box.put('222', 5000);

    expect(WatchProgressStore.read(box, mid: 0, cid: 222), 5000);
    expect(
      WatchProgressStore.read(box, mid: 111, cid: 222),
      5000,
      reason: '登录态读不到旧键，升级后下载视频的续播位置与已看标记会全部归零',
    );
    expect(box.get('111_222'), 5000, reason: 'adopt：旧值挂到当前 mid 名下');
    expect(box.get('222'), 5000, reason: '不删旧键：匿名态仍读得到');
  });

  test('adopt 只搬一次：已有的 scoped 值不会被旧键覆盖', () async {
    await box.put('222', 5000); // 旧键
    await WatchProgressStore.save(box, mid: 111, cid: 222, progress: 1000);

    expect(WatchProgressStore.read(box, mid: 111, cid: 222), 1000);
    expect(box.get('111_222'), 1000);
  });

  test('旧键不存在时不建空值键', () async {
    expect(WatchProgressStore.read(box, mid: 111, cid: 222), isNull);
    expect(
      box.containsKey('111_222'),
      isFalse,
      reason: '读不到就是读不到，不要给每个播放过的 cid 建空记录',
    );
    expect(box.length, 0);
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
    await box.put('999', 7000); // 另一部片的旧键
    await WatchProgressStore.save(box, mid: 111, cid: 222, progress: 1000);
    await WatchProgressStore.save(box, mid: 333, cid: 222, progress: 2000);

    await WatchProgressStore.delete(box, mid: 111, cids: [222]);

    expect(box.containsKey('111_222'), isFalse);
    expect(WatchProgressStore.read(box, mid: 333, cid: 222), 2000);
    expect(box.get('999'), 7000, reason: '不删用户既有数据');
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
