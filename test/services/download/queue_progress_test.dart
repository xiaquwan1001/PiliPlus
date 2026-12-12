// 下载队列推进（B2-05 / B2-06）：
// - 取弹幕 / 取播放地址阶段的归属守卫（暂停后不得继续、不得覆盖 pause）；
// - 单条失败后队列继续下一条，一轮全失败则明确停下（保留失败标记与重试入口）。

import 'dart:io';

import 'package:piliplusplus/models_new/download/bili_download_entry_info.dart';
import 'package:piliplusplus/services/download/download_service.dart';
import 'package:flutter_test/flutter_test.dart';

BiliDownloadEntryInfo entry(
  int cid, {
  int avid = 1,
  required String dir,
}) => BiliDownloadEntryInfo(
  isCompleted: false,
  totalBytes: 1,
  downloadedBytes: 0,
  title: 'p$cid',
  cover: '',
  preferedVideoQuality: 80,
  guessedTotalBytes: 1,
  totalTimeMilli: 1000,
  danmakuCount: 0,
  avid: avid,
  bvid: 'BV1',
  pageData: PageInfo(
    cid: cid,
    page: cid,
    hasAlias: false,
    tid: 0,
  ),
)
  ..pageDirPath = dir
  ..entryDirPath = '$dir/c_$cid';

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('queue_progress_');
  });

  tearDown(() {
    if (tmp.existsSync()) {
      tmp.deleteSync(recursive: true);
    }
  });

  group('downloadStillOwned（取流阶段的归属守卫）', () {
    final e = entry(1, dir: '/x')..status = DownloadStatus.getDanmaku;

    test('代际/条目都对且没被暂停 → 继续', () {
      expect(
        downloadStillOwned(
          generation: 7,
          currentGeneration: 7,
          currentCid: 1,
          entry: e,
        ),
        isTrue,
      );
    });

    test('期间被暂停（状态被置 pause）→ 中止', () {
      e.status = DownloadStatus.pause;
      expect(
        downloadStillOwned(
          generation: 7,
          currentGeneration: 7,
          currentCid: 1,
          entry: e,
        ),
        isFalse,
      );
    });

    test('期间被取消/删除/换条目（代际或 cid 变了）→ 中止', () {
      e.status = DownloadStatus.getDanmaku;
      expect(
        downloadStillOwned(
          generation: 7,
          currentGeneration: 8,
          currentCid: 1,
          entry: e,
        ),
        isFalse,
      );
      expect(
        downloadStillOwned(
          generation: 7,
          currentGeneration: 7,
          currentCid: 2,
          entry: e,
        ),
        isFalse,
      );
      expect(
        downloadStillOwned(
          generation: 7,
          currentGeneration: 7,
          currentCid: null,
          entry: e,
        ),
        isFalse,
      );
    });
  });

  group('shouldContinueAfterFailure（失败推进预算）', () {
    test('队列还有别的条目 → 继续', () {
      expect(
        shouldContinueAfterFailure(consecutiveFailures: 1, queueLength: 3),
        isTrue,
      );
    });

    test('一轮（队列长度次）全失败 → 停下，不做第二轮', () {
      expect(
        shouldContinueAfterFailure(consecutiveFailures: 3, queueLength: 3),
        isFalse,
      );
    });

    test('只有一条且失败 → 明确停下（不是无限重试）', () {
      expect(
        shouldContinueAfterFailure(consecutiveFailures: 1, queueLength: 1),
        isFalse,
      );
    });
  });

  group('DownloadService 暂停与队列推进', () {
    test('取播放地址阶段暂停：pause 不被后续阶段状态覆盖', () async {
      final service = DownloadService();
      final dir = Directory('${tmp.path}/c_1')..createSync();
      final e = entry(1, dir: tmp.path)..status = DownloadStatus.getPlayUrl;
      File('${dir.path}/entry.json').writeAsStringSync('{}');
      service.curDownload.value = e;

      await service.cancelDownload(isDelete: false, downloadNext: false);
      expect(e.status, DownloadStatus.pause);
      expect(service.curDownload.value, same(e));

      // 暂停后 _startDownload 的后续阶段仍可能跑起来：不得把状态改回进行中。
      service.updateCurStatusForTest(DownloadStatus.getPlayUrl);
      expect(e.status, DownloadStatus.pause);
      service.updateCurStatusForTest(DownloadStatus.downloading);
      expect(e.status, DownloadStatus.pause);
      // 且守卫判定这条下载已不属于那次调用。
      expect(
        downloadStillOwned(
          generation: 0,
          currentGeneration: 1,
          currentCid: e.cid,
          entry: e,
        ),
        isFalse,
      );
    });

    test('未暂停时状态更新照常生效', () {
      final service = DownloadService();
      final e = entry(2, dir: tmp.path)..status = DownloadStatus.wait;
      service.curDownload.value = e;
      service.updateCurStatusForTest(DownloadStatus.getPlayUrl);
      expect(e.status, DownloadStatus.getPlayUrl);
    });

    test('单条失败：队列继续下一条，失败条目保留在队尾', () {
      final service = DownloadService();
      final e1 = entry(1, dir: tmp.path);
      final e2 = entry(2, dir: tmp.path);
      final e3 = entry(3, dir: tmp.path);
      service.waitDownloadQueue.addAll([e1, e2, e3]);
      service.curDownload.value = e1..status = DownloadStatus.downloading;

      expect(service.failCurrentForTest(DownloadStatus.failDownload), isTrue);
      // 当前条目被释放，才能轮到下一条。
      expect(service.curDownload.value, isNull);
      // 失败标记保留（用户可手动重试），但不能占住队首。
      expect(e1.status, DownloadStatus.failDownload);
      expect(service.waitDownloadQueue.map((e) => e.cid), [2, 3, 1]);

      service.curDownload.value = e2..status = DownloadStatus.downloading;
      expect(service.failCurrentForTest(DownloadStatus.failPlayUrl), isTrue);
      expect(service.waitDownloadQueue.map((e) => e.cid), [3, 1, 2]);

      // 第三轮：一轮全失败 → 明确停下，条目一条不少。
      service.curDownload.value = e3..status = DownloadStatus.downloading;
      expect(service.failCurrentForTest(DownloadStatus.failDownload), isFalse);
      expect(service.waitDownloadQueue.map((e) => e.cid), [1, 2, 3]);
      expect(e3.status, DownloadStatus.failDownload);
      expect(service.curDownload.value, isNull);
    });

    test('队列只剩一条且失败：停下而不是无限重试', () {
      final service = DownloadService();
      final e = entry(9, dir: tmp.path);
      service.waitDownloadQueue.add(e);
      service.curDownload.value = e..status = DownloadStatus.getDanmaku;

      expect(service.failCurrentForTest(DownloadStatus.failDanmaku), isFalse);
      expect(service.waitDownloadQueue.length, 1);
      expect(e.status, DownloadStatus.failDanmaku);
    });
  });
}
