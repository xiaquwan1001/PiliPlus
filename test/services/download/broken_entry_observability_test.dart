// 坏条目的可观测出口（B7-T5）。
//
// `brokenEntryCount` 之前只有 `debugPrint`：release 下没有出口，坏了几条
// `entry.json` 用户与排查者都看不见（已下好的视频从库里无声消失、文件成孤儿）。
// 现在每条坏文件同时写一行到日志页读的那份 JSONL（`LoggerUtils.getLogsPath()`），
// 且必须能按日志页的解码方式（`Report.fromJson`）读回来。
//
// 同时守「一条坏文件不得连累别的条目」：坏的那条改名 `.broken`，好的照常进库 / 进队列。

import 'dart:convert';
import 'dart:io';

import 'package:piliplusplus/models_new/download/bili_download_entry_info.dart';
import 'package:piliplusplus/services/download/download_service.dart';
import 'package:piliplusplus/services/logger.dart';
import 'package:piliplusplus/utils/path_utils.dart';
import 'package:catcher_2/catcher_2.dart' show Report;
import 'package:flutter_test/flutter_test.dart';

BiliDownloadEntryInfo entry(
  int cid, {
  required String dir,
  bool isCompleted = false,
}) =>
    BiliDownloadEntryInfo(
        isCompleted: isCompleted,
        totalBytes: 100,
        downloadedBytes: 100,
        title: 'p$cid',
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

/// 按 `_readDownloadDirectory` 的期望布局落盘一条 entry.json。
File writeEntryJson(BiliDownloadEntryInfo e) =>
    File('${e.entryDirPath}/entry.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode(e.toJson()));

/// 落盘一条解不开的 entry.json（截断 JSON = 进程被杀 / 断电的等价物）。
File writeBrokenEntryJson(String pageDir, int cid) =>
    File('$pageDir/c_$cid/entry.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{"media_type": 1, "is_com');

Future<void> reload(DownloadService service) async {
  service.initDownloadList();
  await service.waitForInitialization;
}

/// 日志页读日志的那套解码：逐行 `Report.fromJson`。
List<Report> readLogPage(File logFile) => logFile
    .readAsLinesSync()
    .map((line) => Report.fromJson(jsonDecode(line) as Map<String, dynamic>))
    .toList();

void main() {
  late Directory tmp;
  late File logFile;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('broken_entry_observability_');
    downloadPath = tmp.path;
    logFile = File('${tmp.path}/.pili_logs.json')..createSync(recursive: true);
    LoggerUtils.setLogFileForTest(logFile);
  });

  tearDown(() {
    LoggerUtils.setLogFileForTest(null);
    if (tmp.existsSync()) {
      tmp.deleteSync(recursive: true);
    }
  });

  test('一条坏文件：计数 +1，日志页读得到一行，且同目录好条目一条不少', () async {
    final pageDir = '${tmp.path}/100';
    final completed = entry(1, dir: pageDir, isCompleted: true);
    final downloading = entry(2, dir: pageDir);
    writeEntryJson(completed);
    writeEntryJson(downloading);
    final broken = writeBrokenEntryJson(pageDir, 3);

    final service = DownloadService();
    await reload(service);

    expect(service.brokenEntryCount, 1);
    expect(File('${broken.path}.broken').existsSync(), isTrue);

    // 不丢其它条目：已完成的进库，未完成的进队列。
    expect(service.downloadList.map((e) => e.cid), [1]);
    expect(service.waitDownloadQueue.map((e) => e.cid), [2]);

    final logs = readLogPage(logFile);
    expect(logs, hasLength(1), reason: '一条坏文件写一行，不多不少');
    expect(
      logs.single.error.toString(),
      contains('下载元数据损坏：1 条'),
      reason: '计数必须出现在日志页那一行里',
    );
    expect(
      logs.single.error.toString(),
      contains(broken.path),
      reason: '要能定位到是哪条 entry.json',
    );
  });

  test('计数随坏文件递增：两条坏文件 ⇒ 两行，计数 1 然后 2', () async {
    final pageDir = '${tmp.path}/100';
    writeBrokenEntryJson(pageDir, 1);
    writeBrokenEntryJson(pageDir, 2);

    final service = DownloadService();
    await reload(service);

    expect(service.brokenEntryCount, 2);

    final messages = readLogPage(
      logFile,
    ).map((r) => r.error.toString()).toList();
    expect(messages, hasLength(2));
    expect(messages[0], contains('下载元数据损坏：1 条'));
    expect(messages[1], contains('下载元数据损坏：2 条'));
  });

  test('阳性对照：没有坏文件 ⇒ 计数为 0，日志页不出现坏条目行', () async {
    final pageDir = '${tmp.path}/100';
    writeEntryJson(entry(1, dir: pageDir));

    final service = DownloadService();
    await reload(service);

    expect(service.brokenEntryCount, 0);
    expect(service.waitDownloadQueue.map((e) => e.cid), [1]);
    expect(
      logFile.readAsLinesSync().where((l) => l.contains('下载元数据损坏')).toList(),
      isEmpty,
    );
  });
}
