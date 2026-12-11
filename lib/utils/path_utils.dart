import 'dart:io' show Platform, Process;

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:path/path.dart' as path;

late final String tmpDirPath;

late final String appSupportDirPath;

late String downloadPath;

String get defDownloadPath =>
    path.join(appSupportDirPath, PathUtils.downloadDir);

/// Android 下载根目录：`getExternalStorageDirectory()` 拿不到或抛错时回落到
/// [defDownloadPath]。
///
/// `downloadPath` 是 `late String`，Android 分支抛出的异常会被
/// `runStartupSteps` 吞掉而不会中断启动，代价是设置页/下载首次读取时
/// `LateInitializationError`（P3-1）。这里把「取外部存储」抽成可注入的
/// getter，失败也一定给出降级值。
///
/// 不标 `@visibleForTesting`：`main.dart` 的 Android 分支就在生产路径上调它，
/// 标了会触发 `invalid_use_of_visible_for_testing_member`（gate 的 analyze
/// 把 warning 当失败）。
Future<String> resolveAndroidDownloadPath(
  Future<String?> Function() getExternalStorageDirectoryPath,
) async {
  try {
    final externalStorageDirPath = await getExternalStorageDirectoryPath();
    if (externalStorageDirPath != null) {
      return path.join(externalStorageDirPath, PathUtils.downloadDir);
    }
  } catch (e) {
    if (kDebugMode) {
      debugPrint('android download path error: $e');
    }
  }
  return defDownloadPath;
}

abstract final class PathUtils {
  static const videoNameType1 = '0.mp4';
  static const _fileExt = '.m4s';
  static const audioNameType2 = 'audio$_fileExt';
  static const videoNameType2 = 'video$_fileExt';
  static const coverName = 'cover.jpg';
  static const danmakuName = 'danmaku.pb';
  static const downloadDir = 'download';
  static const subtitleDir = 'subtitles';
  static const subtitleExt = '.subtitle';

  static String buildShadersAbsolutePath(
    String baseDirectory,
    List<String> shaders,
  ) {
    return shaders
        .map((shader) => path.join(baseDirectory, shader))
        .join(Platform.isWindows ? ';' : ':');
  }

  static Future<void> openDir(String dirPath) async {
    try {
      final String executable;
      if (Platform.isWindows) {
        executable = 'explorer';
      } else if (Platform.isMacOS) {
        executable = 'open';
      } else if (Platform.isLinux) {
        executable = 'xdg-open';
      } else {
        throw UnimplementedError();
      }
      await Process.run(executable, [dirPath]);
    } catch (e) {
      SmartDialog.showToast(e.toString());
    }
  }
}
