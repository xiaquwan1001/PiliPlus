import 'dart:async' show Timer, unawaited;
import 'dart:io' show Directory;

import 'package:piliplusplus/common/constants.dart';
import 'package:piliplusplus/utils/cache_policy.dart';
import 'package:piliplusplus/utils/platform_utils.dart';
import 'package:piliplusplus/utils/storage_pref.dart';
import 'package:cached_network_image_ce/cached_network_image.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart'
    show MissingPlatformDirectoryException;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

/// 图片磁盘缓存条目的年龄兵底。
///
/// fork 的 `DefaultCacheManager.getFileFromCache` 命中时**不写 metadata**，
/// `validTill` 只在 `_downloadFile`/`putFile` 时写入 ⇒「最近用过」不会续期，
/// 年龄淘汰天然会误杀热文件。所以年龄只作兵底（防止陈旧内容永久占位），
/// 主淘汰策略是 [CacheManager.enforceLimit] 的字节阈值。
const Duration kImageCacheStalePeriod = Duration(days: 30);

/// 会话期采样间隔：`getTotalLength` 只是内存里求和，成本可忽略。
const Duration kCacheTrimInterval = Duration(minutes: 2);

/// 启动后第一次采样的延迟（此时 fork 自己的启动清理刚跑完）。
const Duration kCacheTrimInitialDelay = Duration(seconds: 30);

Future<Directory> _cacheDirectoryProvider() async {
  final tmpDirPath = await PathProviderPlatform.instance.getTemporaryPath();
  if (tmpDirPath == null) {
    throw MissingPlatformDirectoryException(
      'Unable to get temporary directory',
    );
  }
  if (PlatformUtils.isDesktop) {
    return Directory(path.join(tmpDirPath, Constants.appName));
  }
  return Directory(tmpDirPath);
}

abstract final class CacheManager {
  static late final DefaultCacheManager manager;

  static Timer? _trimTimer;

  static Future<void> ensureInitialized() =>
      DefaultCacheManager.init(
        stalePeriod: kImageCacheStalePeriod,
        maxNrOfCacheLength: Pref.maxCacheSize.toInt(),
        cacheDirectoryProvider: _cacheDirectoryProvider,
      ).then((i) {
        manager = i;
        // 包里只在 init 时清理一次（`_cleanupOldFiles`），长会话内缓存会无上限增长
        // （AUDIT lane-3-cache 2.1）→ 启动 30s 后先查一次，之后周期采样。
        startTrimWatch();
      });

  /// 启动会话期清理采样；返回当前这一轮计时器，便于单测取消。
  @visibleForTesting
  static Timer startTrimWatch({
    Duration initialDelay = kCacheTrimInitialDelay,
    Duration interval = kCacheTrimInterval,
    Future<void> Function() onTick = enforceLimit,
  }) {
    stopTrimWatch();
    return _trimTimer = Timer(initialDelay, () {
      unawaited(onTick());
      stopTrimWatch();
      _trimTimer = Timer.periodic(interval, (_) => unawaited(onTick()));
    });
  }

  @visibleForTesting
  static void stopTrimWatch() {
    _trimTimer?.cancel();
    _trimTimer = null;
  }

  // 磁盘缓存主淘汰策略：总占用超过 Pref.maxCacheSize 就清空
  @pragma('vm:notify-debugger-on-exception')
  static Future<void> enforceLimit() async {
    try {
      await enforceLimitWith(
        totalBytes: manager.getTotalLength(),
        limitBytes: Pref.maxCacheSize.toInt(),
        emptyCache: manager.emptyCache,
      );
    } catch (_) {}
  }

  /// 按字节阈值决定是否清空缓存（[emptyCache] 注入，单测用假实现）。
  /// 返回是否真的清空了；`limitBytes <= 0` 表示禁用磁盘缓存。
  @visibleForTesting
  static Future<bool> enforceLimitWith({
    required int totalBytes,
    required int limitBytes,
    required Future<void> Function() emptyCache,
  }) async {
    if (!shouldTrim(totalBytes, limitBytes)) return false;
    await emptyCache();
    return true;
  }

  // 缓存占用：口径与「清除缓存」一致，只算缓存子目录
  @pragma('vm:notify-debugger-on-exception')
  static Future<int> loadApplicationCache() async {
    try {
      return manager.getTotalLength();
    } catch (_) {}
    return 0;
  }

  // 清除缓存子目录及文件缓存
  @pragma('vm:notify-debugger-on-exception')
  static Future<void> clearLibraryCache() async {
    try {
      await manager.emptyCache();
      await clearCacheDirLeftovers(manager.cacheDir);
    } catch (_) {}
  }

  /// 删除缓存子目录里残留的文件/目录（半截 `.tmp`、失去 metadata 的文件）。
  ///
  /// 只动 [_cacheDirectoryProvider] 给出的缓存子目录：应用临时目录里还有别的
  /// 活数据（live photo 临时片段 `$tmpDirPath/<name>`、回复草图截图等），
  /// 整目录删除会误删。fork 自己的 `hive` 元数据库句柄还开着，跳过。
  @visibleForTesting
  static Future<void> clearCacheDirLeftovers(String cacheDir) async {
    final dir = Directory(cacheDir);
    if (!dir.existsSync()) return;
    await for (final entity in dir.list(recursive: false)) {
      if (path.equals(path.basename(entity.path), 'hive')) continue;
      try {
        await entity.delete(recursive: true);
      } catch (_) {}
    }
  }
}
