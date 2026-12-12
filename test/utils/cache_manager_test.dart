import 'dart:io';

import 'package:piliplusplus/utils/cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const int mib = 1024 * 1024;

void main() {
  group('enforceLimitWith（字节阈值主判）', () {
    test('总量未超上限不清空', () async {
      var emptied = 0;
      final trimmed = await CacheManager.enforceLimitWith(
        totalBytes: 100 * mib,
        limitBytes: 512 * mib,
        emptyCache: () async => emptied++,
      );
      expect(trimmed, isFalse);
      expect(emptied, 0, reason: '未超阈值不得动缓存');
    });

    test('总量超过上限清空一次', () async {
      var emptied = 0;
      final trimmed = await CacheManager.enforceLimitWith(
        totalBytes: 512 * mib + 1,
        limitBytes: 512 * mib,
        emptyCache: () async => emptied++,
      );
      expect(trimmed, isTrue);
      expect(emptied, 1);
    });

    test('总量恰好等于上限不清空', () async {
      var emptied = 0;
      final trimmed = await CacheManager.enforceLimitWith(
        totalBytes: 512 * mib,
        limitBytes: 512 * mib,
        emptyCache: () async => emptied++,
      );
      expect(trimmed, isFalse);
      expect(emptied, 0);
    });

    test('上限为 0（禁用磁盘缓存）时有内容就清空', () async {
      var emptied = 0;
      final trimmed = await CacheManager.enforceLimitWith(
        totalBytes: 1,
        limitBytes: 0,
        emptyCache: () async => emptied++,
      );
      expect(trimmed, isTrue);
      expect(emptied, 1);
    });

    test('上限为 0 且无内容时不清空', () async {
      var emptied = 0;
      final trimmed = await CacheManager.enforceLimitWith(
        totalBytes: 0,
        limitBytes: 0,
        emptyCache: () async => emptied++,
      );
      expect(trimmed, isFalse);
      expect(emptied, 0);
    });
  });

  group('startTrimWatch（会话期定时触发）', () {
    tearDown(CacheManager.stopTrimWatch);

    test('启动后先触发一次，之后按周期反复触发', () async {
      var ticks = 0;
      CacheManager.startTrimWatch(
        initialDelay: const Duration(milliseconds: 20),
        interval: const Duration(milliseconds: 20),
        onTick: () async => ticks++,
      );
      await Future<void>.delayed(const Duration(milliseconds: 130));
      expect(ticks, greaterThanOrEqualTo(3), reason: '不能只在启动清一次');
    });

    test('重复启动不叠加计时器', () async {
      var ticks = 0;
      Future<void> tick() async => ticks++;
      CacheManager.startTrimWatch(
        initialDelay: const Duration(milliseconds: 20),
        interval: const Duration(milliseconds: 500),
        onTick: tick,
      );
      CacheManager.startTrimWatch(
        initialDelay: const Duration(milliseconds: 20),
        interval: const Duration(milliseconds: 500),
        onTick: tick,
      );
      await Future<void>.delayed(const Duration(milliseconds: 120));
      CacheManager.stopTrimWatch();
      expect(ticks, 1, reason: '重入只保留最后一轮计时器，首轮首拍已被取消');
    });

    test('停止后不再触发', () async {
      var ticks = 0;
      CacheManager.startTrimWatch(
        initialDelay: const Duration(milliseconds: 10),
        interval: const Duration(milliseconds: 10),
        onTick: () async => ticks++,
      );
      await Future<void>.delayed(const Duration(milliseconds: 40));
      CacheManager.stopTrimWatch();
      final snapshot = ticks;
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(ticks, snapshot);
    });
  });

  group('clearCacheDirLeftovers（清除范围）', () {
    late Directory root;
    late Directory cacheDir;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('pili_cache_test');
      cacheDir = Directory(p.join(root.path, 'cached_network_image_ce'))
        ..createSync();
    });

    tearDown(() async {
      if (root.existsSync()) await root.delete(recursive: true);
    });

    test('只删缓存子目录内容，不动临时目录里的 live photo 片段', () async {
      final image = File(p.join(cacheDir.path, 'abc123.jpg'))
        ..writeAsStringSync('img');
      final partial = File(p.join(cacheDir.path, 'abc123.jpg.1700.tmp'))
        ..writeAsStringSync('half');
      Directory(p.join(cacheDir.path, 'hive')).createSync();
      final meta = File(p.join(cacheDir.path, 'hive', 'box.hive'))
        ..writeAsStringSync('meta');
      final livePhoto = File(p.join(root.path, 'live_123456.mp4'))
        ..writeAsStringSync('video');
      final draft = File(p.join(root.path, 'reply_draft.png'))
        ..writeAsStringSync('png');

      await CacheManager.clearCacheDirLeftovers(cacheDir.path);

      expect(image.existsSync(), isFalse, reason: '缓存图片应删除');
      expect(partial.existsSync(), isFalse, reason: '半截 .tmp 应删除');
      expect(meta.existsSync(), isTrue, reason: 'hive 元数据库句柄还开着，不能删');
      expect(livePhoto.existsSync(), isTrue, reason: 'live photo 临时片段不属缓存');
      expect(draft.existsSync(), isTrue, reason: '临时目录里的其他文件不属缓存');
    });

    test('缓存目录不存在时不抛异常', () async {
      final missing = p.join(root.path, 'not_exists');
      await expectLater(
        CacheManager.clearCacheDirLeftovers(missing),
        completes,
      );
    });
  });
}
