// B3-04：`entry.json` 是跨版本存活的磁盘格式。
//
// 旧版本写的文件会缺键（后加的字段当时还没写）或类型漂移（`"total_bytes": "1234"`）。
// 这两种情况**只该让那个字段回默认值**，不能让 `fromJson` 抛 `TypeError`：抛了之后
// `_readDownloadDirectory` 会把这条当损坏文件改名 `entry.json.broken`
// （`lib/services/download/download_service.dart:200`），那条离线缓存从此永久读不回来。
//
// 前三组是纯 `fromJson`；第四组把「旧 entry.json 落到磁盘再让 DownloadService 读」
// 的真实路径跑一遍（旧写法在这里会进 `brokenEntryCount` 并且再也读不到）。

import 'dart:convert';
import 'dart:io';

import 'package:piliplusplus/models_new/download/bili_download_entry_info.dart';
import 'package:piliplusplus/services/download/download_service.dart';
import 'package:piliplusplus/utils/path_utils.dart';
import 'package:flutter_test/flutter_test.dart';

/// 旧客户端落盘的最小形状：后加的字段（`media_type` 之外的布尔 / 时间戳）一个都没有。
Map<String, dynamic> legacyEntryJson() => <String, dynamic>{
  'is_completed': true,
  'title': 'legacy',
  'total_bytes': 100,
  'downloaded_bytes': 100,
  'cover': '',
  'page_data': {'cid': 7, 'page': 1},
};

void main() {
  group('缺键（旧版本 entry.json）', () {
    test('fromJson 不抛，缺的字段回构造函数默认值', () {
      final entry = BiliDownloadEntryInfo.fromJson(legacyEntryJson(), '/tmp/x');

      expect(entry.mediaType, 1, reason: '缺 media_type ⇒ 构造函数默认值 1');
      expect(entry.hasDashAudio, isFalse);
      expect(entry.canPlayInAdvance, isFalse);
      expect(entry.interruptTransformTempFile, isFalse);
      expect(entry.totalTimeMilli, 0);
      expect(entry.danmakuCount, 0);
      expect(entry.guessedTotalBytes, 0);
      expect(entry.timeUpdateStamp, 0);
      expect(entry.timeCreateStamp, 0);
      expect(entry.preferedVideoQuality, 0);
      expect(entry.avid, 0);
      expect(entry.bvid, '');
      expect(entry.videoQuality, isNull);
      expect(entry.spid, isNull);
    });

    test('嵌套 page_data 缺键也回默认值（不把整条 entry 判死）', () {
      final entry = BiliDownloadEntryInfo.fromJson(legacyEntryJson(), '/tmp/x');

      expect(entry.pageData, isNotNull);
      expect(entry.pageData!.cid, 7);
      expect(entry.pageData!.page, 1);
      expect(entry.pageData!.hasAlias, isFalse);
      expect(entry.pageData!.tid, 0);
      expect(entry.pageData!.width, 0);
      expect(entry.pageData!.rotate, 0);
      expect(entry.cid, 7);
    });
  });

  group('类型漂移', () {
    test('数字字符串 / 数字布尔 / 数字标题都按值解析，不抛', () {
      final entry = BiliDownloadEntryInfo.fromJson(<String, dynamic>{
        ...legacyEntryJson(),
        'media_type': '2',
        'has_dash_audio': 1,
        'is_completed': 'true',
        'total_bytes': '1234',
        'downloaded_bytes': 1.9,
        'title': 42,
        'season_id': 99,
        'page_data': 'not-a-map', // 旧诊断字段漂成 String 时按缺失处理
      }, '/tmp/x');

      expect(entry.mediaType, 2, reason: '字符串数字必须解得开');
      expect(entry.hasDashAudio, isTrue, reason: '数字 1 就是 true');
      expect(entry.isCompleted, isTrue, reason: '字符串 "true" 就是 true');
      expect(entry.totalBytes, 1234);
      expect(entry.downloadedBytes, 1, reason: 'num 走 toInt，不截断成做不了算术的类型');
      expect(entry.title, '42');
      expect(entry.seasonId, '99');
      expect(entry.pageData, isNull, reason: '嵌套字段类型不对就当缺失，不抛');
    });
  });

  group('正常形状往返', () {
    test('toJson → fromJson 字段不丢（宽松取值没改掉正常路径）', () {
      final original = BiliDownloadEntryInfo(
        isCompleted: true,
        totalBytes: 100,
        downloadedBytes: 40,
        title: 'p1',
        cover: 'c',
        videoQuality: 80,
        preferedVideoQuality: 80,
        preferedAudioQuality: 30280,
        qualityPithyDescription: '1080P',
        guessedTotalBytes: 200,
        totalTimeMilli: 3000,
        danmakuCount: 5,
        timeUpdateStamp: 111,
        timeCreateStamp: 222,
        canPlayInAdvance: true,
        interruptTransformTempFile: true,
        avid: 100,
        spid: 9,
        bvid: 'BV1',
        ownerId: 7,
        ownerName: 'up',
        pageData: PageInfo(cid: 1, page: 1, hasAlias: true, tid: 3),
        seasonId: 's1',
      );

      final decoded = BiliDownloadEntryInfo.fromJson(
        jsonDecode(jsonEncode(original.toJson())) as Map<String, dynamic>,
        '/tmp/x',
      );

      expect(decoded.toJson(), original.toJson());
      expect(decoded.pageData!.hasAlias, isTrue);
      expect(decoded.pageData!.tid, 3);
    });
  });

  group('download_service 读盘（真实路径）', () {
    late Directory tmp;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('legacy_entry_');
      downloadPath = tmp.path;
    });

    tearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    test('旧 entry.json 少字段：不算损坏、不改名 .broken、照常进库', () async {
      final pageDir = '${tmp.path}/100';
      final entryDir = Directory('$pageDir/c_7')..createSync(recursive: true);
      final entryFile = File('${entryDir.path}/entry.json')
        ..writeAsStringSync(jsonEncode(legacyEntryJson()));

      final service = DownloadService()..initDownloadList();
      await service.waitForInitialization;

      expect(service.brokenEntryCount, 0, reason: '旧条目缺字段不是「损坏」');
      expect(
        File('${entryFile.path}.broken').existsSync(),
        isFalse,
        reason: '一旦改名隔离，这条离线缓存就永久读不回来了',
      );
      expect(service.downloadList.map((e) => e.cid), [7]);
    });

    test('旧 entry.json 少字段且未完成：进等待队列而不是被隔离', () async {
      final pageDir = '${tmp.path}/100';
      final entryDir = Directory('$pageDir/c_8')..createSync(recursive: true);
      final entryFile = File('${entryDir.path}/entry.json')
        ..writeAsStringSync(
          jsonEncode({
            ...legacyEntryJson(),
            'is_completed': false,
            'page_data': {'cid': 8, 'page': 1},
          }),
        );
      expect(entryFile.existsSync(), isTrue);

      final service = DownloadService()..initDownloadList();
      await service.waitForInitialization;

      expect(service.brokenEntryCount, 0);
      expect(service.waitDownloadQueue.map((e) => e.cid), [8]);
      expect(service.waitDownloadQueue.single.status, DownloadStatus.wait);
    });

    // P2-1：宽容解析不能把「语义上已坏」的文件留成活条目。
    // 基线这种文件在 fromJson 就抛 ⇒ 走 _quarantineEntryFile；宽容之后必须在
    // 读盘处补回同一判定，否则 `entry.cid`（`pageData!.cid`）在后面 NPE。

    test('page_data 是好 JSON 但不是 Map：判坏、改名 .broken、不留活条目', () async {
      final pageDir = '${tmp.path}/100';
      final entryDir = Directory('$pageDir/c_9')..createSync(recursive: true);
      File('${entryDir.path}/entry.json').writeAsStringSync(
        jsonEncode({
          ...legacyEntryJson(),
          'page_data': [1, 2],
          'source': null,
        }),
      );

      final service = DownloadService()..initDownloadList();
      await service.waitForInitialization;

      expect(
        service.brokenEntryCount,
        1,
        reason: '没有 page_data/source ⇒ 取不到 cid',
      );
      expect(service.downloadList, isEmpty, reason: '不得留一条 cid 取不到的活条目');
      expect(service.waitDownloadQueue, isEmpty);
      expect(File('${entryDir.path}/entry.json.broken').existsSync(), isTrue);
    });

    test('cid 是 "abc"（解析成 0）：判坏，不当成 cid 0 的正常条目', () async {
      final pageDir = '${tmp.path}/100';
      final entryDir = Directory('$pageDir/c_10')..createSync(recursive: true);
      File('${entryDir.path}/entry.json').writeAsStringSync(
        jsonEncode({
          ...legacyEntryJson(),
          'page_data': {'cid': 'abc', 'page': 1},
        }),
      );

      final service = DownloadService()..initDownloadList();
      await service.waitForInitialization;

      expect(service.brokenEntryCount, 1);
      expect(service.downloadList, isEmpty);
      expect(File('${entryDir.path}/entry.json.broken').existsSync(), isTrue);
    });

    test('source 在但 cid 也坏：同样判坏（不按 source.cid = 0 进库）', () async {
      final pageDir = '${tmp.path}/100';
      final entryDir = Directory('$pageDir/c_11')..createSync(recursive: true);
      File('${entryDir.path}/entry.json').writeAsStringSync(
        jsonEncode({
          ...legacyEntryJson(),
          'page_data': null,
          'source': {'av_id': 'abc', 'cid': 0},
        }),
      );

      final service = DownloadService()..initDownloadList();
      await service.waitForInitialization;

      expect(service.brokenEntryCount, 1);
      expect(service.downloadList, isEmpty);
    });
  });
}
