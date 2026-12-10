/// 播放加载状态的纯计算部分：速率格式化、恢复播放等待时间估计。
///
/// 这里只做与 UI / mpv 无关的算术，便于离线单测
/// （见 `test/utils/load_stats_test.dart`）。
abstract final class LoadStats {
  /// 低于该速率视为「没有有效数据到达」（mpv cache-speed 抖动很大，
  /// 几 KB/s 的值在卡死时也会零星出现）。
  static const int minSpeedBps = 4 << 10;

  /// 恢复播放所需的前向缓冲时长。
  /// mpv `--cache-pause-wait` 默认 1s：缓冲到该值即从 buffering 状态恢复；
  /// PiliPlus 未覆盖该选项（只有 cache-secs / demuxer-hysteresis-secs）。
  static const double resumeCacheSecs = 1.0;

  /// 估计值上限，超过只报「超过 30 分钟」（避免给出荒谬的精确值）。
  static const Duration maxWait = Duration(minutes: 30);

  /// 估算从当前缓冲状态恢复播放还需多久。
  ///
  /// 模型：码率 ≈ fileSize / duration（DASH 分片为单文件，逼近准确）；
  /// 还缺 [targetCacheSecs] - [cacheAheadSecs] 秒数据，
  /// 按 [speedBps] 下载这些字节所需时间即等待时间。
  ///
  /// 返回 null 表示不可估：速率低于 [minSpeedBps]，或缺少文件大小 / 时长
  /// （此时宁可诚实地说「无法估计」，也不编造数字）。
  static Duration? estimateResumeWait({
    required int speedBps,
    required int fileSizeBytes,
    required double durationSecs,
    required double cacheAheadSecs,
    double targetCacheSecs = resumeCacheSecs,
  }) {
    if (speedBps < minSpeedBps) return null;
    if (fileSizeBytes <= 0 || durationSecs <= 0) return null;
    final missingSecs = targetCacheSecs - cacheAheadSecs;
    if (missingSecs <= 0) return Duration.zero;
    final bitrateBps = fileSizeBytes / durationSecs;
    final secs = missingSecs * bitrateBps / speedBps;
    if (!secs.isFinite || secs <= 0) return Duration.zero;
    final wait = Duration(milliseconds: (secs * 1000).round());
    return wait > maxWait ? maxWait : wait;
  }

  /// 网络读取速率（字节/秒）→ 人类可读，如 `320 KB/s`、`1.4 MB/s`。
  static String formatSpeed(int bps) {
    if (bps <= 0) return '0 KB/s';
    if (bps < 1024) return '$bps B/s';
    if (bps < 1024 * 1024) return '${(bps / 1024).round()} KB/s';
    return '${(bps / (1024 * 1024)).toStringAsFixed(1)} MB/s';
  }

  /// 等待时间 → `约 8 秒` / `约 1 分 20 秒` / `超过 30 分钟`；null → `无法估计`。
  static String formatWait(Duration? wait) {
    if (wait == null) return '无法估计';
    if (wait >= maxWait) return '超过 30 分钟';
    final secs = wait.inMilliseconds / 1000;
    if (secs < 60) {
      final text = secs % 1 == 0 ? secs.round().toString() : secs.toStringAsFixed(1);
      return '约 $text 秒';
    }
    final m = wait.inMinutes;
    final s = wait.inSeconds - m * 60;
    return s == 0 ? '约 $m 分钟' : '约 $m 分 $s 秒';
  }
}
