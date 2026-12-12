// 音频进度不得造假（B2-14）：
// DASH 双流下视频流先下完时状态是 `audioDownloading`，此时 `downloadedBytes`
// 必须保持原值（< totalBytes）——旧实现无条件写满值，UI 显示 100% 并把这个
// 假进度写进 entry.json，进程被杀后重启就是「看起来下完但 isCompleted=false」。

import 'dart:convert';
import 'dart:io';

import 'package:piliplusplus/models_new/download/bili_download_entry_info.dart';
import 'package:piliplusplus/services/download/download_service.dart';
import 'package:flutter_test/flutter_test.dart';

BiliDownloadEntryInfo entry(
  int cid, {
  required String dir,
  int downloadedBytes = 40,
}) =>
    BiliDownloadEntryInfo(
        isCompleted: false,
        totalBytes: 100,
        downloadedBytes: downloadedBytes,
        title: 'p$cid',
        typeTag: '80',
        cover: '',
        preferedVideoQuality: 80,
        guessedTotalBytes: 100,
        totalTimeMilli: 1000,
        danmakuCount: 0,
        avid: 100,
        bvid: 'BV1',
        pageData: PageInfo(cid: cid, page: cid, hasAlias: false, tid: 0),
      )
      ..pageDirPath = dir
      ..entryDirPath = '$dir/c_$cid';

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('audio_progress_');
  });

  tearDown(() {
    if (tmp.existsSync()) {
      tmp.deleteSync(recursive: true);
    }
  });

  Map<String, dynamic> onDisk(BiliDownloadEntryInfo e) =>
      jsonDecode(File('${e.entryDirPath}/entry.json').readAsStringSync())
          as Map<String, dynamic>;

  group('视频流结束时的进度收尾', () {
    test('音频还在下：不写满值，落盘值也一致', () async {
      Directory('${tmp.path}/c_1').createSync(recursive: true);
      final e = entry(1, dir: tmp.path);
      final service = DownloadService()..curDownload.value = e;

      await service.videoDoneForTest(
        audioManagerStatus: DownloadStatus.downloading,
      );

      expect(e.status, DownloadStatus.audioDownloading);
      expect(
        e.downloadedBytes,
        lessThan(e.totalBytes),
        reason: '音频没下完就不能显示 100%',
      );
      expect(e.downloadedBytes, 40);
      expect(e.isCompleted, isFalse);
      expect(
        onDisk(e)['downloaded_bytes'],
        40,
        reason: '落盘的进度必须和内存一致（否则重启后假 100%）',
      );
    });

    test('音频已下完（completed）：进度拉满并进列表', () async {
      Directory('${tmp.path}/c_1').createSync(recursive: true);
      final e = entry(1, dir: tmp.path);
      final service = DownloadService()..curDownload.value = e;

      await service.videoDoneForTest();

      expect(e.status, DownloadStatus.completed);
      expect(e.downloadedBytes, e.totalBytes);
      expect(e.isCompleted, isTrue);
      expect(service.downloadList.map((e) => e.cid), [1]);
      expect(onDisk(e)['downloaded_bytes'], e.totalBytes);
    });

    test('音频下载失败：同样不得写满值，状态是 failDownloadAudio', () async {
      Directory('${tmp.path}/c_1').createSync(recursive: true);
      final e = entry(1, dir: tmp.path);
      final service = DownloadService()..curDownload.value = e;

      await service.videoDoneForTest(
        audioManagerStatus: DownloadStatus.failDownload,
      );

      expect(e.status, DownloadStatus.failDownloadAudio);
      expect(e.downloadedBytes, lessThan(e.totalBytes));
      expect(onDisk(e)['downloaded_bytes'], lessThan(e.totalBytes));
    });
  });
}
