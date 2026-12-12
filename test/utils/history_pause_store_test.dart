import 'dart:io';

import 'package:piliplusplus/utils/storage_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// 「观看历史已暂停」快照的账号维度读写（REVIEW-FS 2026-12-10 §3 问题 2）。
///
/// 用真实 Hive 箱驱动生产代码 [HistoryPauseStore]，不在测试里重写键逻辑。
///
/// 阴性对照（改回旧实现 → 本文件变红）：
/// - `HistoryPauseStore.read` 只读旧键 `LocalCacheKey.historyPause`（= 改前
///   `Pref.historyPause` 的实现）：第一组「登录态读到当前账号的值」红；
/// - `HistoryPauseStore.read` 不 adopt 旧键：第二组「旧键搬到当前账号」红；
/// - `HistoryPauseStore.read` 不删旧键：第二组「别的账号不继承」红；
/// - `HistoryPauseStore.read` 去掉 try/catch：第四组「读失败不抛错」红；
/// - `Pref.historyPause` 改回读裸旧键：最后一组源码扫描线红。
void main() {
  late Directory tempDir;
  late Box<dynamic> box;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-b3-s2-hp-');
    Hive.init(tempDir.path);
    box = await Hive.openBox<dynamic>('localCache');
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  setUp(() async {
    await box.clear();
  });

  test('登录态读到的是当前账号的值，不串到别的账号', () async {
    await HistoryPauseStore.save(box, mid: 111, paused: true);
    await HistoryPauseStore.save(box, mid: 333, paused: false);

    expect(HistoryPauseStore.read(box, mid: 111), isTrue);
    expect(HistoryPauseStore.read(box, mid: 333), isFalse);
    expect(HistoryPauseStore.read(box, mid: 0), isFalse, reason: '匿名无快照即未暂停');
  });

  test('旧键里的历史值被当前账号 adopt 一次，别的账号不继承', () async {
    await box.put(LocalCacheKey.historyPause, true); // 升级前的全局键

    expect(
      HistoryPauseStore.read(box, mid: 111),
      isTrue,
      reason: '曾暂停过历史的用户升级后不能被冻结在已暂停',
    );
    expect(box.get('${LocalCacheKey.historyPause}_111'), isTrue);
    expect(
      box.containsKey(LocalCacheKey.historyPause),
      isFalse,
      reason: '只搬一次：旧键留在原地会让下一个账号继承别人的状态',
    );
    expect(HistoryPauseStore.read(box, mid: 333), isFalse);
    expect(HistoryPauseStore.read(box, mid: 0), isFalse);
  });

  test('旧键与 scoped 键都不存在时不建空值键', () async {
    expect(HistoryPauseStore.read(box, mid: 111), isFalse);
    expect(box.containsKey('${LocalCacheKey.historyPause}_111'), isFalse);
    expect(box.length, 0);
  });

  test('读失败（箱已关闭）返回未暂停，不抛错', () async {
    final closed = await Hive.openBox<dynamic>('closedBox');
    await closed.put('historyPause_111', true);
    await closed.close();

    expect(HistoryPauseStore.read(closed, mid: 111), isFalse);
  });

  test('读侧都走 HistoryPauseStore，没有裸旧键读者回流', () {
    final pref = File('lib/utils/storage_pref.dart').readAsStringSync();
    expect(
      RegExp(
        r'HistoryPauseStore\s*\.\s*read\(\s*_localCache,\s*mid:\s*'
        r'Accounts\.history\.mid\)',
      ).hasMatch(pref),
      isTrue,
      reason: 'Pref.historyPause 只读裸旧键 ⇒ 曾暂停历史的用户永久停在 true',
    );

    final offenders = [
      for (final path in <String>[
        'lib/utils/storage_pref.dart',
        'lib/utils/request_utils.dart',
        'lib/pages/history/controller.dart',
        'lib/pages/history/base_controller.dart',
        'lib/pages/live_room/controller.dart',
        'lib/pages/article/controller.dart',
        'lib/plugin/pl_player/controller.dart',
      ])
        if (RegExp(
          r'localCache\s*\.\s*(get|put)\(\s*LocalCacheKey\.historyPause',
        ).hasMatch(File(path).readAsStringSync()))
          path,
    ];
    expect(offenders, isEmpty, reason: '裸 historyPause 键会跨账号串状态');
  });
}
