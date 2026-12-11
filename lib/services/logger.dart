import 'dart:async' show Timer, unawaited;
import 'dart:io';

import 'package:PiliPlus/utils/json_file_handler.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:catcher_2/utils/log_printer.dart';
import 'package:flutter/foundation.dart';
import 'package:logger/logger.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 单份日志上限：超过即轮转。
const int kLogMaxBytes = 1 << 20;

/// 轮转后保留的历史份数（不含当前文件）。
const int kLogKeepCount = 5;

/// 会话期轮转检查间隔。
const Duration kLogRotateCheckInterval = Duration(minutes: 5);

/// 是否该轮转当前日志（纯函数，时钟/大小由调用方给）。
///
/// 触发条件：单份超过 [maxBytes]，或当前文件已经跨天（按天分卷）；
/// 空文件不轮转，避免未开日志时也天天产空分卷。
bool shouldRotateLog({
  required int sizeBytes,
  required DateTime lastModified,
  required DateTime now,
  int maxBytes = kLogMaxBytes,
}) {
  if (sizeBytes >= maxBytes) return true;
  if (sizeBytes == 0) return false;
  return lastModified.year != now.year ||
      lastModified.month != now.month ||
      lastModified.day != now.day;
}

/// 轮转 `<basePath>`：当前文件改名为 `.1`，历史 `.n` 顺移到 `.n+1`，
/// 超出 [keepCount] 份的直接删除。只做文件系统操作（目录可注入，便于单测）。
Future<void> rotateLogFiles(
  String basePath, {
  int keepCount = kLogKeepCount,
}) async {
  // 先清掉超额的尾部，避免顺移时被覆盖/残留
  final dir = Directory(p.dirname(basePath));
  final prefix = '${p.basename(basePath)}.';
  final stale = <File>[];
  await for (final entity in dir.list(recursive: false)) {
    if (entity is! File) continue;
    final name = p.basename(entity.path);
    if (!name.startsWith(prefix)) continue;
    final index = int.tryParse(name.substring(prefix.length));
    if (index == null || index > keepCount) stale.add(entity);
  }
  for (final file in stale) {
    try {
      await file.delete();
    } catch (_) {}
  }

  for (var i = keepCount; i >= 1; i--) {
    final source = File(i == 1 ? basePath : '$basePath.${i - 1}');
    if (!source.existsSync()) continue;
    await source.rename('$basePath.$i');
  }
}

/// 删除 `<basePath>` 的所有轮转历史（`clearLogs` 用，避免「清空日志」后
/// 历史分卷仍留在磁盘上）。
Future<void> deleteRotatedLogFiles(String basePath) async {
  final dir = Directory(p.dirname(basePath));
  final prefix = '${p.basename(basePath)}.';
  await for (final entity in dir.list(recursive: false)) {
    if (entity is! File) continue;
    final name = p.basename(entity.path);
    if (!name.startsWith(prefix)) continue;
    if (int.tryParse(name.substring(prefix.length)) == null) continue;
    try {
      await entity.delete();
    } catch (_) {}
  }
}

/// 检查 [basePath] 并按需轮转（大小/天），返回是否发生轮转。
///
/// 不碰打开中的句柄：真正需要在 `LoggerUtils` 里先关掉 `JsonFileHandler`
/// 持有的 `RandomAccessFile` 才能改名，见 [LoggerUtils.rotateNow]。
Future<bool> rotateLogIfNeeded({
  required String basePath,
  int maxBytes = kLogMaxBytes,
  int keepCount = kLogKeepCount,
  DateTime Function() clock = DateTime.now,
}) async {
  final file = File(basePath);
  if (!file.existsSync()) return false;
  if (!shouldRotateLog(
    sizeBytes: file.lengthSync(),
    lastModified: file.lastModifiedSync(),
    now: clock(),
    maxBytes: maxBytes,
  )) {
    return false;
  }
  await rotateLogFiles(basePath, keepCount: keepCount);
  return true;
}

final logger = Logger(
  filter: ProductionFilter(),
  printer: PrettyLogPrinter(
    dateTimeFormat: PrettyLogPrinter.toEncodableFallback,
  ),
  level: kDebugMode ? .trace : .warning,
);

abstract final class LoggerUtils {
  static File? _logFile;

  /// 轮转失败计数（只增不清）：用于观测「日志静默失效」。
  @visibleForTesting
  static int rotateFailureCount = 0;

  /// 直接指定当前日志文件（单测用，[null] 清空缓存）。
  @visibleForTesting
  static void setLogFileForTest(File? file) => _logFile = file;

  static Timer? _rotateTimer;

  static Future<File> getLogsPath() async {
    if (_logFile != null) return _logFile!;

    String dir = (await getApplicationDocumentsDirectory()).path;
    final String filename = p.join(dir, '.pili_logs.json');
    final File file = File(filename);
    if (!file.existsSync()) {
      await file.create(recursive: true);
    }
    startRotationWatch();
    return _logFile = file;
  }

  /// 启动会话期轮转检查（幂等）：日志只在运行时增长，没有写入钩子可挂，
  /// 所以靠定时 stat 一次文件大小/修改日。
  @visibleForTesting
  static void startRotationWatch({
    Duration interval = kLogRotateCheckInterval,
    Future<void> Function() onTick = rotateNow,
  }) {
    if (_rotateTimer != null) return;
    _rotateTimer = Timer.periodic(interval, (_) => unawaited(onTick()));
  }

  @visibleForTesting
  static void stopRotationWatch() {
    _rotateTimer?.cancel();
    _rotateTimer = null;
  }

  /// 轮转当前日志。追加句柄由 [JsonFileHandler] 持有，所以先 flush+close，
  /// 改名后再打开新文件并把新句柄交还给它。
  static Future<void> rotateNow() async {
    try {
      final file = await getLogsPath();
      final now = DateTime.now();
      if (!shouldRotateLog(
        sizeBytes: file.lengthSync(),
        lastModified: file.lastModifiedSync(),
        now: now,
      )) {
        return;
      }
      await JsonFileHandler.add((raf) async {
        // 关掉句柄再改名，否则新日志会继续写进已改名为 `.1` 的旧 inode
        await raf.flush();
        await raf.close();
        await rotateLogIfNeeded(basePath: file.path);
        return file.open(mode: FileMode.writeOnlyAppend);
      });
    } catch (e, s) {
      // 别静默吞：轮转失败会连带影响后续写入，至少留痕 + 可观测计数
      rotateFailureCount++;
      debugPrint('日志轮转失败（累计 $rotateFailureCount 次）：$e\n$s');
    }
  }

  static Future<bool> clearLogs() async {
    try {
      if (Pref.enableLog) {
        await JsonFileHandler.add(
          (raf) => raf.setPosition(0).then((raf) => raf.truncate(0)),
        );
        await deleteRotatedLogFiles((await getLogsPath()).path);
      } else {
        final file = await getLogsPath();
        await file.writeAsBytes(const [], flush: true);
        await deleteRotatedLogFiles(file.path);
      }
    } catch (e) {
      // if (kDebugMode) debugPrint('Error clearing file: $e');
      return false;
    }
    return true;
  }
}
