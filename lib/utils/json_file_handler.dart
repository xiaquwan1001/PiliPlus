import 'dart:convert';
import 'dart:io';

import 'package:piliplusplus/services/logger.dart';
import 'package:catcher_2/catcher_2.dart';
import 'package:flutter/foundation.dart';

class JsonFileHandler extends ReportHandler {
  final bool enableDeviceParameters;
  final bool enableApplicationParameters;
  final bool enableStackTrace;
  final bool enableCustomParameters;
  final bool printLogs;
  final bool handleWhenRejected;

  static Future<RandomAccessFile> _future = _openLog();

  /// 串行链当前持有的句柄，用于在重开前把关不掉的旧 fd 关掉（B2-15 残余）。
  static RandomAccessFile? _currentRaf;

  /// 打开追加句柄。测试可替换（单测里没有 path_provider）。
  static Future<RandomAccessFile> _openLog() {
    final override = _openLogOverride;
    final open = override != null ? override() : _openLogFile();
    return open.then((raf) => _currentRaf = raf);
  }

  static Future<RandomAccessFile> Function()? _openLogOverride;

  static Future<RandomAccessFile> _openLogFile() => LoggerUtils.getLogsPath()
      .then((file) => file.open(mode: FileMode.writeOnlyAppend))
      .then((raf) => raf.writeFrom(const []))
      .then(_flush);

  /// 注入重新打开日志文件的实现（[null] 恢复默认）。
  @visibleForTesting
  static void setOpenLogForTest(Future<RandomAccessFile> Function()? open) {
    _openLogOverride = open;
  }

  /// 把串行链的当前句柄换成 [future]（单测用）。
  @visibleForTesting
  static Future<void> setFutureForTest(Future<RandomAccessFile> future) {
    _future = future;
    return future.then((raf) => _currentRaf = raf, onError: (_) {});
  }

  JsonFileHandler._({
    this.enableDeviceParameters = true,
    this.enableApplicationParameters = true,
    this.enableStackTrace = true,
    this.enableCustomParameters = true,
    this.printLogs = false,
    this.handleWhenRejected = false,
  });

  static Future<JsonFileHandler?> init({
    bool enableDeviceParameters = true,
    bool enableApplicationParameters = true,
    bool enableStackTrace = true,
    bool enableCustomParameters = true,
    bool printLogs = false,
    bool handleWhenRejected = false,
  }) async {
    try {
      await _future;
      return JsonFileHandler._(
        enableDeviceParameters: enableDeviceParameters,
        enableApplicationParameters: enableApplicationParameters,
        enableStackTrace: enableStackTrace,
        enableCustomParameters: enableCustomParameters,
        printLogs: printLogs,
        handleWhenRejected: handleWhenRejected,
      );
    } catch (e, s) {
      logger.e('Init log file', error: e, stackTrace: s);
      return null;
    }
  }

  static Future<RandomAccessFile> _flush(RandomAccessFile raf) => raf.flush();

  static Future<RandomAccessFile> add(
    Future<RandomAccessFile> Function(RandomAccessFile) onValue,
  ) {
    final write = _future.then(onValue).then(_flush);
    // 失败只污染这一次写入（句柄可能已关闭/损坏）：重建句柄，别让
    // 一条 failed Future 把后续所有 add 都短路掉（B2-15）。
    _future = write.catchError((Object e, StackTrace s) {
      logger.e(
        'Log file write failed, reopening handle',
        error: e,
        stackTrace: s,
      );
      return _reopen();
    });
    return write;
  }

  /// 重新打开日志文件，作为串行链的新链表头。
  ///
  /// 旧句柄多半已损坏（写入失败），但 fd 仍是开着的：先尽力关掉再开新的，
  /// 否则连续失败会一直累积 fd（B2-15 残余）。
  static Future<RandomAccessFile> _reopen() async {
    final stale = _currentRaf;
    _currentRaf = null;
    try {
      await stale?.close();
    } catch (_) {
      // 已关闭/已失效的句柄：忽略，下面照常开新句柄
    }
    return _openLog();
  }

  @override
  Future<bool> handle(Report report) async {
    try {
      await _processReport(report);
      return true;
    } catch (exc, stackTrace) {
      logger.e(
        'Write Json Exception occurred',
        error: exc,
        stackTrace: stackTrace,
      );
      return false;
    }
  }

  Future<void> _processReport(Report report) {
    if (printLogs) {
      logger.d('Writing report to file');
    }
    final json = report.toJson(
      enableDeviceParameters: enableDeviceParameters,
      enableApplicationParameters: enableApplicationParameters,
      enableStackTrace: enableStackTrace,
      enableCustomParameters: enableCustomParameters,
    );
    return add((raf) => raf.writeString('${jsonEncode(json)}\n'));
  }
}
