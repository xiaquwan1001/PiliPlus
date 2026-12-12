import 'package:piliplusplus/plugin/pl_player/utils/load_stats.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // 10 分钟 75MB 的视频 → 码率 128000 B/s
  const fileSize = 75 * 1024 * 1024;
  const durationSecs = 600.0;
  const bitrateBps = fileSize / durationSecs;

  group('estimateResumeWait', () {
    test('按码率与速率线性换算', () {
      // 还差 1s 数据（=128000B），速率两倍码率 → 0.5s
      final wait = LoadStats.estimateResumeWait(
        speedBps: (bitrateBps * 2).round(),
        fileSizeBytes: fileSize,
        durationSecs: durationSecs,
        cacheAheadSecs: 0,
      );
      expect(wait!.inMilliseconds, closeTo(500, 5));
    });

    test('已有足够缓冲 → 0', () {
      expect(
        LoadStats.estimateResumeWait(
          speedBps: 1 << 20,
          fileSizeBytes: fileSize,
          durationSecs: durationSecs,
          cacheAheadSecs: 2,
        ),
        Duration.zero,
      );
    });

    test('速率低于门限 → 不可估（不许编造数字）', () {
      expect(
        LoadStats.estimateResumeWait(
          speedBps: LoadStats.minSpeedBps - 1,
          fileSizeBytes: fileSize,
          durationSecs: durationSecs,
          cacheAheadSecs: 0,
        ),
        isNull,
      );
      expect(
        LoadStats.estimateResumeWait(
          speedBps: 0,
          fileSizeBytes: fileSize,
          durationSecs: durationSecs,
          cacheAheadSecs: 0,
        ),
        isNull,
      );
    });

    test('文件大小/时长未知 → 不可估', () {
      for (final (size, secs) in [(0, durationSecs), (fileSize, 0.0)]) {
        expect(
          LoadStats.estimateResumeWait(
            speedBps: 1 << 20,
            fileSizeBytes: size,
            durationSecs: secs,
            cacheAheadSecs: 0,
          ),
          isNull,
        );
      }
    });

    test('极慢速率被截断到上限，不给荒谬精确值', () {
      final wait = LoadStats.estimateResumeWait(
        speedBps: LoadStats.minSpeedBps,
        fileSizeBytes: 3 * 1024 * 1024 * 1024,
        durationSecs: 60,
        cacheAheadSecs: 0,
      );
      expect(wait, LoadStats.maxWait);
    });
  });

  group('formatSpeed', () {
    test('分档', () {
      expect(LoadStats.formatSpeed(0), '0 KB/s');
      expect(LoadStats.formatSpeed(-5), '0 KB/s');
      expect(LoadStats.formatSpeed(512), '512 B/s');
      expect(LoadStats.formatSpeed(320 * 1024), '320 KB/s');
      expect(LoadStats.formatSpeed((1.4 * 1024 * 1024).round()), '1.4 MB/s');
    });
  });

  group('formatWait', () {
    test('分档', () {
      expect(LoadStats.formatWait(null), '无法估计');
      expect(LoadStats.formatWait(const Duration(milliseconds: 800)), '约 0.8 秒');
      expect(LoadStats.formatWait(const Duration(seconds: 8)), '约 8 秒');
      expect(LoadStats.formatWait(const Duration(seconds: 80)), '约 1 分 20 秒');
      expect(LoadStats.formatWait(const Duration(minutes: 2)), '约 2 分钟');
      expect(LoadStats.formatWait(LoadStats.maxWait), '超过 30 分钟');
    });
  });
}
