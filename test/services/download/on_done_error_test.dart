// `_onDone` 的失败默认值（B7-T4）。
//
// 错误路径上 `_downloadManager` 缺失（起流就失败 / manager 已被释放）时，默认
// 值必须是 `failDownload`；默认成 `pause` 等于谎报「用户按了暂停」——
// `_onVideoDone` 见到 pause 直接返回，条目留在队列里而队列不再推进（静默停摆）。
// 成功路径的默认值保持原语义（pause），本次只修错误路径。

import 'dart:io';

import 'package:piliplusplus/models_new/download/bili_download_entry_info.dart';
import 'package:piliplusplus/services/download/download_service.dart';
import 'package:piliplusplus/utils/path_utils.dart';
import 'package:flutter_test/flutter_test.dart';

/// 只接管「开始下一条」：真实实现会去取弹幕 / 播放地址（要联网）。
class _AdvanceSpy extends DownloadService {
  int nextDownloadCalls = 0;

  @override
  void nextDownload() {
    nextDownloadCalls++;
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
    tmp = Directory.systemTemp.createTempSync('on_done_error_');
    downloadPath = tmp.path;
  });

  tearDown(() {
    if (tmp.existsSync()) {
      tmp.deleteSync(recursive: true);
    }
  });

  /// 当前条目 + 一条排队（队列长度 2 ⇒ 一条失败后 `_failAndAdvance` 会放行）。
  _AdvanceSpy serviceWithQueue() {
    final service = _AdvanceSpy();
    final downloading = entry(1, dir: '${tmp.path}/100');
    final queued = entry(2, dir: '${tmp.path}/200');
    service
      ..downloadList.add(downloading)
      ..waitDownloadQueue.addAll([downloading, queued])
      ..curDownload.value = downloading
      ..curDownload.value!.status = DownloadStatus.downloading;
    return service;
  }

  group('错误路径 + videoStatus = pause（真暂停）', () {
    test('仍然走 pause 分支：状态保持暂停，不标记失败、不推进队列', () async {
      final service = serviceWithQueue();
      final current = service.curDownload.value!;

      await service.videoDoneForTest(
        error: 'download failed',
        videoManagerStatus: DownloadStatus.pause,
      );

      expect(current.status, DownloadStatus.pause, reason: '用户暂停的语义必须保住');
      expect(service.curDownload.value, same(current), reason: '暂停不该释放当前条目');
      expect(service.nextDownloadCalls, 0, reason: '暂停是用户动作，队列停在原地');
    });
  });

  group('错误路径 + manager 缺失（_onDone 的默认值）', () {
    test('默认 failDownload：标记失败、释放当前条目并推进队列', () async {
      final service = serviceWithQueue();
      final current = service.curDownload.value!;

      await service.onDoneForTest('start request failed');

      expect(
        current.status,
        DownloadStatus.failDownload,
        reason: 'manager 缺失的失败不得默认成 pause（谎报用户暂停）',
      );
      expect(service.curDownload.value, isNull, reason: '失败条目要释放当前位');
      expect(
        service.nextDownloadCalls,
        1,
        reason: '失败后队列必须自己推进，否则整条队列静默停摆',
      );
      expect(
        service.waitDownloadQueue.map((e) => e.cid),
        [2, 1],
        reason: '失败条目排到队尾，不占住队首',
      );
    });

    test('阳性对照：成功路径 manager 缺失时默认值仍是 pause（原语义不变）', () async {
      final service = _AdvanceSpy();
      final groupDir = '${tmp.path}/100';
      final current = entry(1, dir: groupDir);
      Directory(current.entryDirPath).createSync(recursive: true);
      service
        ..waitDownloadQueue.add(current)
        ..curDownload.value = current
        ..curDownload.value!.status = DownloadStatus.downloading;

      await service.onDoneForTest(null);

      expect(current.status, DownloadStatus.pause, reason: '成功路径默认值未改动');
      expect(service.nextDownloadCalls, 0, reason: '成功路径不推进队列');
      expect(service.curDownload.value, same(current));
    });
  });
}
