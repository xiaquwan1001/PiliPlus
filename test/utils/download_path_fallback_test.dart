import 'dart:io';

import 'package:piliplusplus/utils/path_utils.dart';
import 'package:flutter_test/flutter_test.dart';

/// P3-1：`_initDownPath` 的 Android 分支原来直接 `getExternalStorageDirectory()`，
/// 抛错时异常被 `runStartupSteps` 吞掉，而 `downloadPath` 是 `late String`，
/// 设置页/下载首次读取即 `LateInitializationError`（比启动失败更隐蔽）。
///
/// 这里驱动抽出来的生产解析函数：注入抛异常的 getter，断言回落
/// [defDownloadPath] 且不抛。
void main() {
  setUpAll(() {
    // appSupportDirPath 是顶层 `late final`，本测试是唯一赋值点；
    // defDownloadPath = appSupportDirPath/download。
    appSupportDirPath = '/data/user/0/app';
  });

  group('resolveAndroidDownloadPath', () {
    test('getExternalStorageDirectory 抛错 → 回落 defDownloadPath 且不抛', () async {
      final resolved = await resolveAndroidDownloadPath(
        () async => throw const FileSystemException('no external storage'),
      );

      expect(resolved, defDownloadPath);
      expect(resolved, '/data/user/0/app/download');
    });

    test('getExternalStorageDirectory 返回 null → 回落 defDownloadPath', () async {
      final resolved = await resolveAndroidDownloadPath(() async => null);

      expect(resolved, defDownloadPath);
    });

    test('正常返回 → 拼上 download 子目录', () async {
      final resolved = await resolveAndroidDownloadPath(
        () async => '/storage/emulated/0/Android/data/app/files',
      );

      expect(resolved, '/storage/emulated/0/Android/data/app/files/download');
      expect(resolved, isNot(defDownloadPath));
    });
  });
}
