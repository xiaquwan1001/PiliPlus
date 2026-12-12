// 删除下载页（B2-07）：
// 只删这一页的目录，不能递归删 avid 父目录 —— 父目录下还有同视频其它 P
// （可能正在下载 / 排队）时，它们必须原样保留。

import 'dart:io';

import 'package:piliplusplus/models_new/download/bili_download_entry_info.dart';
import 'package:piliplusplus/services/download/download_service.dart';
import 'package:flutter_test/flutter_test.dart';

BiliDownloadEntryInfo entry(int cid, {bool isCompleted = true, String dir = ''}) =>
    BiliDownloadEntryInfo(
      isCompleted: isCompleted,
      totalBytes: 1,
      downloadedBytes: 1,
      title: 'p$cid',
      cover: '',
      preferedVideoQuality: 80,
      guessedTotalBytes: 1,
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
  late String groupDir;

  // 同一视频（avid=100）下先下 P1、P2：P1 已完成，P2 还在下。
  File pageFile(String cid, String name) =>
      File('$groupDir/c_$cid/$name')..createSync(recursive: true);

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('delete_page_');
    groupDir = '${tmp.path}/100';
    pageFile('1', 'entry.json');
    pageFile('2', 'video.m4s');
  });

  tearDown(() {
    if (tmp.existsSync()) {
      tmp.deleteSync(recursive: true);
    }
  });

  group('deletePageDir', () {
    test('只删这一页，avid 父目录与同视频其它 P 原样保留', () async {
      await deletePageDir(
        groupDirPath: groupDir,
        entryDirPath: '$groupDir/c_1',
      );
      expect(Directory('$groupDir/c_1').existsSync(), isFalse);
      expect(Directory(groupDir).existsSync(), isTrue);
      expect(File('$groupDir/c_2/video.m4s').existsSync(), isTrue);
    });

    test('删掉父目录下最后一页时才清掉空的父目录', () async {
      await deletePageDir(
        groupDirPath: groupDir,
        entryDirPath: '$groupDir/c_2',
      );
      expect(Directory(groupDir).existsSync(), isTrue);
      await deletePageDir(
        groupDirPath: groupDir,
        entryDirPath: '$groupDir/c_1',
      );
      expect(Directory(groupDir).existsSync(), isFalse);
    });
  });

  group('DownloadService.deleteDownload', () {
    test('删单页不影响同视频正在下载的另一页与队列', () async {
      final service = DownloadService();
      final page1 = entry(1, dir: groupDir);
      final page2 = entry(2, isCompleted: false, dir: groupDir)
        ..status = DownloadStatus.downloading;
      service.downloadList.add(page1);
      service.waitDownloadQueue.add(page2);
      service.curDownload.value = page2;

      await service.deleteDownload(
        entry: page1,
        removeList: true,
        removeQueue: true,
        refresh: false,
      );

      expect(service.downloadList, isEmpty);
      expect(Directory('$groupDir/c_1').existsSync(), isFalse);
      // 正在下载的 P 没被取消、目录和文件都在、还留在队列里。
      expect(service.curDownload.value, same(page2));
      expect(page2.status, DownloadStatus.downloading);
      expect(service.waitDownloadQueue.map((e) => e.cid), [2]);
      expect(File('$groupDir/c_2/video.m4s').existsSync(), isTrue);
      expect(Directory(groupDir).existsSync(), isTrue);
    });
  });

  group('DownloadService.deletePage', () {
    test('整组删除只逐页删，不递归删父目录里本服务不认识的条目', () async {
      // 本服务不知道的残留：可能是另一条在飞下载写下的目录。
      pageFile('9', 'partial.m4s');

      final service = DownloadService();
      final page1 = entry(1, dir: groupDir);
      final page2 = entry(2, isCompleted: false, dir: groupDir);
      service.downloadList.add(page1);
      service.waitDownloadQueue.add(page2);

      await service.deletePage(pageDirPath: groupDir, refresh: false);

      expect(service.downloadList, isEmpty);
      expect(service.waitDownloadQueue, isEmpty);
      expect(Directory('$groupDir/c_1').existsSync(), isFalse);
      expect(Directory('$groupDir/c_2').existsSync(), isFalse);
      // 关键断言：父目录没有被 Directory(...).tryDel(recursive: true) 整棵删掉。
      expect(Directory(groupDir).existsSync(), isTrue);
      expect(File('$groupDir/c_9/partial.m4s').existsSync(), isTrue);
    });
  });
}
