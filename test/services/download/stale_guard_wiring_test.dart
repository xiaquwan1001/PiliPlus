// `_startDownload` 里每个 await 之后的归属守卫（P2-3），以及「取流阶段暂停后
// 状态不被覆盖、不再开 DownloadManager」的接线（P2-2b / B2-06）。
//
// 驱动的是真实 `_startDownload`：只把两处必须联网的动作（取弹幕、取播放地址）
// 换成可控实现，守卫、落盘、开 DownloadManager 全部走生产代码。

import 'dart:io';

import 'package:piliplusplus/models_new/download/bili_download_entry_info.dart';
import 'package:piliplusplus/models_new/download/bili_download_media_file_info.dart';
import 'package:piliplusplus/services/download/download_service.dart';
import 'package:piliplusplus/utils/path_utils.dart';
import 'package:flutter_test/flutter_test.dart';

/// 只替换「取弹幕」与「取播放地址」两步要联网的动作。
class _StageService extends DownloadService {
  _StageService({this.danmakuOk = true});

  final bool danmakuOk;

  /// 落盘阶段（`Future.wait`）里触发暂停，模拟用户在这一段点暂停。
  Future<void> Function()? onWritePhase;

  int mediaFileInfoCalls = 0;

  @override
  Future<bool> downloadDanmaku({
    required BiliDownloadEntryInfo entry,
    bool isUpdate = false,
  }) async => danmakuOk;

  @override
  Future<bool> updatePlayInfo(BiliDownloadEntryInfo entry) async {
    final hook = onWritePhase;
    if (hook != null) await hook();
    return true;
  }
}

// pgc（ep/source）条目：`pageData` 为 null，才会跳过读设置的那一步。
BiliDownloadEntryInfo sourceEntry(int cid, {required String dir}) =>
    BiliDownloadEntryInfo(
      isCompleted: false,
      totalBytes: 100,
      downloadedBytes: 0,
      title: 'p$cid',
      typeTag: '80',
      cover: '',
      preferedVideoQuality: 80,
      guessedTotalBytes: 100,
      totalTimeMilli: 1000,
      danmakuCount: 0,
      avid: 100,
      bvid: 'BV1',
      source: SourceInfo(avId: 100, cid: cid),
    )
      ..pageDirPath = dir
      ..entryDirPath = '$dir/c_$cid';

BiliDownloadMediaInfo type2Info() => Type2(
  duration: 1000,
  video: [
    Type2File(
      id: 80,
      baseUrl: 'http://127.0.0.1:9/video.m4s',
      bandwidth: 1,
      codecid: 7,
      size: 100,
      md5: '',
      noRexcode: true,
      width: 1920,
      height: 1080,
    ),
  ],
  audio: [
    Type2File(
      id: 30280,
      baseUrl: 'http://127.0.0.1:9/audio.m4s',
      bandwidth: 1,
      codecid: 0,
      size: 100,
      md5: '',
      noRexcode: true,
    ),
  ],
);

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('stale_guard_');
  });

  tearDown(() {
    if (tmp.existsSync()) {
      tmp.deleteSync(recursive: true);
    }
  });

  File indexFile(String entryDir) => File('$entryDir/80/index.json');
  File videoFile(String entryDir) =>
      File('$entryDir/80/${PathUtils.videoNameType2}');

  group('_startDownload 的归属守卫（每个 await 之后）', () {
    test('取弹幕失败但已不归本代际：不记失败、不动队列', () async {
      final service = _StageService(danmakuOk: false);
      Directory('${tmp.path}/c_1').createSync();
      final e = sourceEntry(1, dir: tmp.path)..status = DownloadStatus.pause;
      service
        ..curDownload.value = e
        ..waitDownloadQueue.add(e);

      // 代际已变（暂停 / 取消 / 换条目）：失败分支的守卫必须中止。
      await service.startDownloadForTest(e, 0);
      expect(e.status, DownloadStatus.pause, reason: '不得被写成 failDanmaku');
      expect(service.waitDownloadQueue.first, same(e), reason: '队列不得被挪动');
      expect(service.curDownload.value, same(e));

      // 阳性对照：同一条目在代际仍是自己的时候，失败必须落地并释放当前条目。
      service.curDownload.value = e..status = DownloadStatus.downloading;
      await service.startDownloadForTest(e, 0);
      expect(e.status, DownloadStatus.failDanmaku);
    });

    test('取弹幕成功但已不归本代际：不更新状态、不取播放地址', () async {
      final service = _StageService();
      Directory('${tmp.path}/c_1').createSync();
      final e = sourceEntry(1, dir: tmp.path)..status = DownloadStatus.pause;
      service
        ..curDownload.value = e
        ..mediaFileInfoForTest = (entry) {
          service.mediaFileInfoCalls++;
          return Future.value(type2Info());
        };

      await service.startDownloadForTest(e, 0);
      expect(service.mediaFileInfoCalls, 0, reason: '取弹幕之后的守卫没拦住');
      expect(e.status, DownloadStatus.pause);
      expect(indexFile(e.entryDirPath).existsSync(), isFalse);

      // 阳性对照：连贯的调用确实走到取地址这一步。（随后读设置会抛——测试环境
      // 没有 Hive——异常在 `_startDownload` 内被接住，不影响本断言。）
      e.status = DownloadStatus.wait;
      await service.startDownloadForTest(e, 0);
      expect(service.mediaFileInfoCalls, 1);
    });

    test('取地址期间被暂停：不落盘、不建 DownloadManager、状态停在 pause', () async {
      final service = _StageService();
      final dir = Directory('${tmp.path}/c_1')..createSync();
      File('${dir.path}/entry.json').writeAsStringSync('{}');
      final e = sourceEntry(1, dir: tmp.path)..status = DownloadStatus.wait;
      service
        ..curDownload.value = e
        ..mediaFileInfoForTest = (entry) async {
          service.mediaFileInfoCalls++;
          // B2-06 的真实时序：用户就在这个 await 期间点了暂停。
          await service.cancelDownload(isDelete: false, downloadNext: false);
          return type2Info();
        };

      await service.startDownloadForTest(e, 0);

      expect(service.mediaFileInfoCalls, 1);
      expect(e.status, DownloadStatus.pause, reason: 'pause 不得被阶段状态覆盖');
      expect(indexFile(e.entryDirPath).existsSync(), isFalse, reason: '不该落盘');
      expect(
        videoFile(e.entryDirPath).existsSync(),
        isFalse,
        reason: '暂停后不得再开 DownloadManager',
      );
    });

    test('落盘期间被暂停：index.json 已写但不再建 DownloadManager', () async {
      final service = _StageService();
      final dir = Directory('${tmp.path}/c_1')..createSync();
      File('${dir.path}/entry.json').writeAsStringSync('{}');
      final e = sourceEntry(1, dir: tmp.path)..status = DownloadStatus.wait;
      service.cachePlayInfo = true;
      service.curDownload.value = e;
      service.mediaFileInfoForTest = (entry) => Future.value(type2Info());
      // 落盘的 `Future.wait` 里触发暂停（updatePlayInfo 这一步）。
      service.onWritePhase = () =>
          service.cancelDownload(isDelete: false, downloadNext: false);

      await service.startDownloadForTest(e, 0);

      expect(
        indexFile(e.entryDirPath).existsSync(),
        isTrue,
        reason: '落盘已经发生，说明确实走到了第 4 处守卫',
      );
      expect(
        videoFile(e.entryDirPath).existsSync(),
        isFalse,
        reason: '落盘之后的守卫必须拦住 DownloadManager',
      );
      expect(e.status, DownloadStatus.pause);
    });
  });
}
