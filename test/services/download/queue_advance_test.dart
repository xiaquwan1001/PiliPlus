// 下载队列推进（P3-2 / P3-3）：
// - 删掉「正在下载的那一组」之后，队列要自己推进到下一条（有别的在飞任务时不许抢）；
// - `_completeDownload` 写盘失败时，条目不能从队列和列表里一起消失。

import 'dart:io';

import 'package:piliplusplus/models_new/download/bili_download_entry_info.dart';
import 'package:piliplusplus/services/download/download_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// 只接管「开始下一条」这一步：真实实现会去取弹幕 / 播放地址（要联网）。
class _QueueService extends DownloadService {
  final started = <int>[];

  @override
  Future<void> queueDownload(BiliDownloadEntryInfo entry) async {
    started.add(entry.cid);
  }
}

BiliDownloadEntryInfo entry(int cid, {required String dir}) =>
    BiliDownloadEntryInfo(
      isCompleted: false,
      totalBytes: 10,
      downloadedBytes: 0,
      title: 'p$cid',
      cover: '',
      preferedVideoQuality: 80,
      guessedTotalBytes: 10,
      totalTimeMilli: 1000,
      danmakuCount: 0,
      avid: cid,
      bvid: 'BV1',
      pageData: PageInfo(cid: cid, page: cid, hasAlias: false, tid: 0),
    )
      ..pageDirPath = dir
      ..entryDirPath = '$dir/c_$cid';

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('queue_advance_');
  });

  tearDown(() {
    if (tmp.existsSync()) {
      tmp.deleteSync(recursive: true);
    }
  });

  group('deletePage 之后推进队列（P3-2）', () {
    test('删掉的正是正在下载的那一组：队列自动开始下一条', () async {
      final service = _QueueService();
      final groupDir = '${tmp.path}/100';
      File('$groupDir/c_1/entry.json').createSync(recursive: true);
      final downloading = entry(1, dir: groupDir);
      final queued = entry(2, dir: '${tmp.path}/200');

      service
        ..downloadList.add(downloading)
        ..waitDownloadQueue.add(queued)
        ..curDownload.value = downloading
        ..curDownload.value!.status = DownloadStatus.downloading;

      await service.deletePage(pageDirPath: groupDir);

      expect(service.started, [2], reason: '删除后队列必须自己推进');
      expect(service.downloadList.contains(downloading), isFalse);
      expect(service.curDownload.value, isNull);
    });

    test('当前还有别的在飞任务（删的是别组）：不许抢它', () async {
      final service = _QueueService();
      final groupDir = '${tmp.path}/100';
      File('$groupDir/c_1/entry.json').createSync(recursive: true);
      final queuedInGroup = entry(2, dir: groupDir);
      final otherDownloading = entry(3, dir: '${tmp.path}/300');
      final queuedOther = entry(4, dir: '${tmp.path}/400');

      service
        ..waitDownloadQueue.addAll([queuedInGroup, queuedOther])
        ..curDownload.value = otherDownloading
        ..curDownload.value!.status = DownloadStatus.downloading;

      await service.deletePage(pageDirPath: groupDir);

      expect(service.started, isEmpty, reason: '在飞的下载不该被抢走队列');
      expect(service.waitDownloadQueue.contains(queuedInGroup), isFalse);
      // 别组的排队条目仍在队首，等当前这条下完自然接手。
      expect(service.waitDownloadQueue.single, same(queuedOther));
    });

    test('当前条目处于暂停（非在飞）：删别组不得静默恢复用户暂停的队列', () async {
      final service = _QueueService();
      final otherGroup = '${tmp.path}/300';
      File('$otherGroup/c_3/entry.json').createSync(recursive: true);
      final paused = entry(1, dir: '${tmp.path}/100');
      final queued = entry(2, dir: '${tmp.path}/200');

      service
        ..waitDownloadQueue.addAll([paused, queued])
        ..curDownload.value = paused
        ..curDownload.value!.status = DownloadStatus.pause;

      await service.deletePage(pageDirPath: otherGroup);

      expect(
        service.started,
        isEmpty,
        reason: '用户暂停的队列不得因删除别组而自行重启（REVIEW-B5 §P2-1）',
      );
      expect(service.waitDownloadQueue, containsAll([paused, queued]));
    });
  });

  group('_completeDownload 写盘失败（P3-3）', () {
    test('索引写不进：条目留在队列里并标记失败，不掉出两个列表', () async {
      final service = _QueueService();
      // 父目录不存在 ⇒ entry.json 写失败（磁盘满 / 目录被删的等价物）。
      final broken = entry(1, dir: '${tmp.path}/missing');
      service
        ..waitDownloadQueue.add(broken)
        ..curDownload.value = broken
        ..curDownload.value!.status = DownloadStatus.downloading;

      await service.completeDownloadForTest();

      expect(broken.isCompleted, isFalse);
      expect(broken.status, DownloadStatus.failDownload);
      expect(
        service.waitDownloadQueue.contains(broken),
        isTrue,
        reason: '写盘失败的条目不能凭空消失',
      );
      expect(service.downloadList.contains(broken), isFalse);
      expect(service.curDownload.value, isNull);
    });

    test('写盘失败的条目排到队尾，队列继续下一条', () async {
      final service = _QueueService();
      final broken = entry(1, dir: '${tmp.path}/missing');
      final next = entry(2, dir: '${tmp.path}/200');
      service
        ..waitDownloadQueue.addAll([broken, next])
        ..curDownload.value = broken
        ..curDownload.value!.status = DownloadStatus.downloading;

      await service.completeDownloadForTest();

      expect(service.waitDownloadQueue.map((e) => e.cid), [2, 1]);
      expect(service.started, [2], reason: '失败条目不该占住队首');
    });

    test('阳性对照：写盘成功则入列表、出队列', () async {
      final service = _QueueService();
      final dir = Directory('${tmp.path}/c_1')..createSync(recursive: true);
      File('${dir.path}/entry.json').writeAsStringSync('{}');
      final e = entry(1, dir: tmp.path);
      service
        ..waitDownloadQueue.add(e)
        ..curDownload.value = e
        ..curDownload.value!.status = DownloadStatus.downloading;

      await service.completeDownloadForTest();

      expect(e.isCompleted, isTrue);
      expect(service.downloadList.contains(e), isTrue);
      expect(service.waitDownloadQueue, isEmpty);
    });
  });
}
