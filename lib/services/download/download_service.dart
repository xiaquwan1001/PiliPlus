import 'dart:async';
import 'dart:convert' show jsonDecode, jsonEncode;
import 'dart:io' show Directory, File;

import 'package:piliplusplus/grpc/dm.dart';
import 'package:piliplusplus/http/download.dart';
import 'package:piliplusplus/http/init.dart';
import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/http/sponsor_block.dart';
import 'package:piliplusplus/http/video.dart';
import 'package:piliplusplus/models/common/video/base_quality.dart';
import 'package:piliplusplus/models_new/download/bili_download_entry_info.dart';
import 'package:piliplusplus/models_new/download/bili_download_media_file_info.dart';
import 'package:piliplusplus/models_new/pgc/pgc_info_model/episode.dart' as pgc;
import 'package:piliplusplus/models_new/pgc/pgc_info_model/result.dart';
import 'package:piliplusplus/models_new/video/video_detail/data.dart';
import 'package:piliplusplus/models_new/video/video_detail/episode.dart' as ugc;
import 'package:piliplusplus/models_new/video/video_detail/page.dart';
import 'package:piliplusplus/models_new/video/video_play_info/subtitle.dart';
import 'package:piliplusplus/services/download/download_manager.dart';
import 'package:piliplusplus/services/download/resume_policy.dart';
import 'package:piliplusplus/services/logger.dart';
import 'package:piliplusplus/utils/accounts.dart';
import 'package:piliplusplus/utils/cache_manager.dart';
import 'package:piliplusplus/utils/danmaku_utils.dart';
import 'package:piliplusplus/utils/extension/file_ext.dart';
import 'package:piliplusplus/utils/extension/string_ext.dart';
import 'package:piliplusplus/utils/id_utils.dart';
import 'package:piliplusplus/utils/path_utils.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:piliplusplus/utils/storage_key.dart';
import 'package:piliplusplus/utils/storage_pref.dart';
import 'package:piliplusplus/utils/subtitle_utils.dart';
import 'package:flutter/foundation.dart'
    show kDebugMode, debugPrint, VoidCallback, visibleForTesting;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as path;
import 'package:synchronized/synchronized.dart';

// ref https://github.com/10miaomiao/bilimiao2/blob/master/bilimiao-download/src/main/java/cn/a10miaomiao/bilimiao/download/DownloadService.kt

/// 「取弹幕 / 取播放地址」阶段每个 await 之后的归属守卫。
///
/// 传代际而不是直接查状态：这些阶段可能持续数百毫秒到数秒，期间用户点了暂停
/// （`cancelDownload(isDelete: false)` 只置 `pause`，不清 `curDownload`/`_curCid`，
/// 所以光比 cid 拦不住）、取消删除、或队列换了下一条。任一情况都必须中止，
/// 既不能再创建 `DownloadManager`，也不能再把 `pause` 覆盖回「进行中」。
bool downloadStillOwned({
  required int generation,
  required int currentGeneration,
  required int? currentCid,
  required BiliDownloadEntryInfo entry,
}) =>
    generation == currentGeneration &&
    currentCid == entry.cid &&
    entry.status != DownloadStatus.pause;

/// 单条失败后是否继续取下一条。
///
/// 一条失败不能让整条队列静默停摆（20 条睡前后台下载，第 3 条挂了剩 17 条永远不动），
/// 但也不能无限重试：一轮（队列长度次）连续失败就停下，失败条目带着失败标记
/// 留在队列里等用户手动重试。
bool shouldContinueAfterFailure({
  required int consecutiveFailures,
  required int queueLength,
}) => consecutiveFailures < queueLength;

/// 删除一个下载条目目录。
///
/// [groupDirPath] 是视频 / 番剧的父目录（`avid` / `s_<seasonId>`），[entryDirPath]
/// 是这一页自己的目录（`c_<cid>` / 剧集目录）。只删这一页：父目录下还有别的 P
/// （可能是正在下载的那一个）时不能递归删父目录。父目录空了才顺手清掉。
Future<void> deletePageDir({
  required String groupDirPath,
  required String entryDirPath,
}) async {
  final entryDir = Directory(entryDirPath);
  if (entryDir.existsSync()) {
    await entryDir.tryDel(recursive: true);
  }
  final groupDir = Directory(groupDirPath);
  if (groupDir.existsSync() && !await groupDir.lengthGte(1)) {
    await groupDir.tryDel();
  }
}

class DownloadService extends GetxService {
  static const _entryFile = 'entry.json';
  static const _indexFile = 'index.json';
  static const _maxDanmakuConcurrency = 4;

  final _downloadLock = Lock();

  /// `entry.json` 的写锁。`_startDownload` 里的 `updateUgcSegments(entry)` 是不
  /// await 的火并忘调用，它会与进度 / 完成时的写重叠；只有串行化之后，
  /// 「写 tmp 再 rename」才真的不会丢数据。
  final _entryWriteLock = Lock();

  /// 解不开的 `entry.json` 条数（改名成 `entry.json.broken` 的同时 +1）。
  /// 读目录时不再静默跳过坏条目，坏了几条要能被观测到。
  int brokenEntryCount = 0;

  final flagNotifier = SetNotifier();
  final waitDownloadQueue = RxList<BiliDownloadEntryInfo>();
  final downloadList = <BiliDownloadEntryInfo>[];

  int? _curCid;
  int? get curCid => _curCid;
  final curDownload = Rxn<BiliDownloadEntryInfo>();

  /// 下载代际：每次开始 / 暂停 / 取消 / 删除都 +1。取弹幕、取播放地址这些
  /// await 阶段的旧调用用它判断自己是否已经被暂停 / 取消 / 替换。
  int _generation = 0;

  /// 队列连续失败次数：成功一次清零，一轮全失败就停下队列。
  int _consecutiveFailures = 0;

  void _updateCurStatus(DownloadStatus status) {
    final entry = curDownload.value;
    if (entry == null) return;
    // 暂停是用户动作，不能被随后的阶段更新（取弹幕 / 取地址 / 下载）覆盖回去。
    if (entry.status == DownloadStatus.pause) return;
    curDownload
      ..value!.status = status
      ..refresh();
  }

  DownloadManager? _downloadManager;
  DownloadManager? _audioDownloadManager;

  late Future<void> waitForInitialization;

  // late：构造 `DownloadService` 不该触碰存储（单测直接 new 它来验证队列状态机）。
  late var cachePlayInfo = Pref.cachePlayInfo;
  void toggleCachePlayInfo() {
    cachePlayInfo = !cachePlayInfo;
    GStorage.setting.put(SettingBoxKey.cachePlayInfo, cachePlayInfo);
  }

  @override
  void onInit() {
    super.onInit();
    initDownloadList();
  }

  void initDownloadList() {
    waitForInitialization = _readDownloadList();
  }

  Future<void> _readDownloadList() async {
    // 重建前必须清空队列：设置里改 / 重置下载目录会再调一次
    // `initDownloadList()`，不清就会把同一批未完成条目再加一遍（队列翻倍，
    // 完成时按 == 移除的可能是另一个副本，最后同一视频进库两次）。
    waitDownloadQueue.clear();
    downloadList.clear();
    final downloadDir = Directory(await _getDownloadPath());
    await for (final dir in downloadDir.list()) {
      if (dir is Directory) {
        downloadList.addAll(await _readDownloadDirectory(dir));
      }
    }
    downloadList.sort((a, b) => b.timeUpdateStamp.compareTo(a.timeUpdateStamp));
  }

  @pragma('vm:notify-debugger-on-exception')
  Future<List<BiliDownloadEntryInfo>> _readDownloadDirectory(
    Directory pageDir,
  ) async {
    final result = <BiliDownloadEntryInfo>[];

    if (!pageDir.existsSync()) {
      return result;
    }

    await for (final entryDir in pageDir.list()) {
      if (entryDir is Directory) {
        final entryDirPath = entryDir.path;
        final entryFile = File(path.join(entryDirPath, _entryFile));
        if (entryFile.existsSync()) {
          try {
            final entryJson = await entryFile.readAsString();
            final entry =
                BiliDownloadEntryInfo.fromJson(
                    jsonDecode(entryJson),
                    entryDirPath,
                  )
                  ..pageDirPath = pageDir.path
                  ..entryDirPath = entryDirPath;
            _ensureEntryIdentity(entry);
            if (entry.isCompleted) {
              result.add(entry);
            } else {
              waitDownloadQueue.add(entry..status = DownloadStatus.wait);
            }
          } catch (e) {
            await _quarantineEntryFile(entryFile, e);
          }
        }
      }
    }

    return result;
  }

  /// 宽容解析之后必须补回「身份字段拿不到 = 文件已坏」的判定。
  ///
  /// `fromJson` 现在缺键/类型漂移不再抛（B3-04），代价是 `page_data` 漂成非 Map
  /// 或 `cid` 漂成 `"abc"` 时能构造出一条**没有 cid** 的 entry。而
  /// `entry.cid` 是 `source?.cid ?? pageData!.cid`：
  /// - `pageData == null && source == null` ⇒ 任何取 cid 的地方 NPE；
  /// - 解析出的 cid 为 0 ⇒ 列表去重 / 队列推进按同一个 cid 撞在一起。
  ///
  /// 基线这种行为在 `fromJson` 就抛、走 `_quarantineEntryFile`；宽容之后要在
  /// 这里补同一判定，否则「语义上已坏」的文件会变成活条目（P2-1）。
  void _ensureEntryIdentity(BiliDownloadEntryInfo entry) {
    final cid = entry.source?.cid ?? entry.pageData?.cid ?? 0;
    if (cid <= 0) {
      throw const FormatException('entry.json 缺 page_data/source 或 cid 无效');
    }
  }

  /// 损坏的 `entry.json`：改名成 `entry.json.broken` + 计数 + 日志。
  ///
  /// 静默跳过 / debug 下 rethrow 都不行：跳过会让已下好的视频从库里无声消失
  /// （文件成孤儿永久占空间），rethrow 会让所有等 `waitForInitialization` 的
  /// 页面一起炸。留证 + 可观测计数，等用户手动重下。
  Future<void> _quarantineEntryFile(File entryFile, Object error) async {
    brokenEntryCount++;
    final message =
        '下载元数据损坏：$brokenEntryCount 条（已改名 .broken）'
        '：${entryFile.path}：$error';
    debugPrint(
      'broken entry.json (#$brokenEntryCount): ${entryFile.path}: $error',
    );
    // 光有 `debugPrint` 不够：release 下没有出口，坏了几条用户和排查者都看不见
    // （视频文件变孤儿、只能看到内容凭空消失）。同时写一行到日志页能读的 JSONL。
    await LoggerUtils.writeLine(message);
    try {
      await entryFile.rename('${entryFile.path}.broken');
    } catch (e) {
      debugPrint('rename broken entry.json failed: $e');
    }
  }

  void downloadVideo({
    required Part page,
    VideoDetailData? videoDetail,
    ugc.EpisodeItem? videoArc,
    required VideoQuality videoQuality,
    AudioQuality? audioQuality,
    SeasonInfo? seasonInfo,
  }) {
    final cid = page.cid!;
    if (downloadList.indexWhere((e) => e.cid == cid) != -1) {
      return;
    }
    if (waitDownloadQueue.indexWhere((e) => e.cid == cid) != -1) {
      return;
    }
    final pageData = PageInfo(
      cid: cid,
      page: page.page!,
      from: page.from,
      part: page.part,
      vid: page.vid,
      hasAlias: false,
      tid: 0,
      width: 0,
      height: 0,
      rotate: 0,
      downloadTitle: '视频已缓存完成',
      downloadSubtitle: videoDetail?.title ?? videoArc!.title,
    );
    final currentTime = DateTime.now().millisecondsSinceEpoch;
    final entry = BiliDownloadEntryInfo(
      mediaType: 2,
      hasDashAudio: false,
      isCompleted: false,
      totalBytes: 0,
      downloadedBytes: 0,
      title: videoDetail?.title ?? videoArc!.title!,
      typeTag: videoQuality.code.toString(),
      cover: (videoDetail?.pic ?? videoArc!.cover!).http2https,
      preferedVideoQuality: videoQuality.code,
      preferedAudioQuality: audioQuality?.code,
      qualityPithyDescription: videoQuality.desc,
      guessedTotalBytes: 0,
      totalTimeMilli: (page.duration ?? 0) * 1000,
      danmakuCount:
          videoDetail?.stat?.danmaku ?? videoArc?.arc?.stat?.danmaku ?? 0,
      timeUpdateStamp: currentTime,
      timeCreateStamp: currentTime,
      canPlayInAdvance: true,
      interruptTransformTempFile: false,
      avid: videoDetail?.aid ?? videoArc!.aid!,
      spid: 0,
      seasonId: null,
      ep: null,
      source: null,
      bvid: videoDetail?.bvid ?? videoArc!.bvid!,
      ownerId: videoDetail?.owner?.mid ?? videoArc?.arc?.author?.mid,
      ownerName: videoDetail?.owner?.name ?? videoArc?.arc?.author?.name,
      pageData: pageData,
      seasonInfo: seasonInfo,
    );
    _createDownload(entry);
  }

  void downloadBangumi({
    required int index,
    required PgcInfoModel pgcItem,
    required pgc.EpisodeItem episode,
    required VideoQuality quality,
    AudioQuality? audioQuality,
  }) {
    final cid = episode.cid!;
    if (downloadList.indexWhere((e) => e.cid == cid) != -1) {
      return;
    }
    if (waitDownloadQueue.indexWhere((e) => e.cid == cid) != -1) {
      return;
    }
    final currentTime = DateTime.now().millisecondsSinceEpoch;
    final source = SourceInfo(
      avId: episode.aid!,
      cid: cid,
    );
    final ep = EpInfo(
      avId: source.avId,
      page: index,
      danmaku: source.cid,
      cover: episode.cover!,
      episodeId: episode.id!,
      index: episode.title!,
      indexTitle: episode.longTitle ?? '',
      showTitle: episode.showTitle,
      from: episode.from ?? 'bangumi',
      seasonType: pgcItem.type ?? (episode.from == 'pugv' ? -1 : 0),
      width: 0,
      height: 0,
      rotate: 0,
      link: episode.link ?? '',
      bvid: episode.bvid ?? IdUtils.av2bv(source.avId),
      sortIndex: index,
    );
    final entry = BiliDownloadEntryInfo(
      mediaType: 2,
      hasDashAudio: false,
      isCompleted: false,
      totalBytes: 0,
      downloadedBytes: 0,
      title: pgcItem.seasonTitle ?? pgcItem.title ?? '',
      typeTag: quality.code.toString(),
      cover: episode.cover!,
      preferedVideoQuality: quality.code,
      preferedAudioQuality: audioQuality?.code,
      qualityPithyDescription: quality.desc,
      guessedTotalBytes: 0,
      totalTimeMilli:
          (episode.duration ?? 0) *
          (episode.from == 'pugv' ? 1000 : 1), // pgc millisec,, pugv sec
      danmakuCount: pgcItem.stat?.danmaku ?? 0,
      timeUpdateStamp: currentTime,
      timeCreateStamp: currentTime,
      canPlayInAdvance: true,
      interruptTransformTempFile: false,
      spid: 0,
      seasonId: pgcItem.seasonId!.toString(),
      bvid: episode.bvid ?? IdUtils.av2bv(source.avId),
      avid: source.avId,
      ep: ep,
      source: source,
      ownerId: pgcItem.upInfo?.mid,
      ownerName: pgcItem.upInfo?.uname,
      pageData: null,
    );
    _createDownload(entry);
  }

  Future<void> _createDownload(BiliDownloadEntryInfo entry) async {
    final entryDir = await _getDownloadEntryDir(entry);
    entry
      ..pageDirPath = entryDir.parent.path
      ..entryDirPath = entryDir.path
      ..status = DownloadStatus.wait;
    await _updateBiliDownloadEntryJson(entry);
    waitDownloadQueue.add(entry);
    // 与 Batch5 `deletePage` 的新语义对齐：只有「当前没有条目」才立刻开始下。
    // 当前条目停在 pause 时 `isDownloading == false`，但它仍是用户可见的当前
    // 条目——旧写法会在这里静默恢复用户暂停的队列。
    if (curDownload.value == null) {
      queueDownload(entry);
    }
  }

  Future<Directory> _getDownloadEntryDir(BiliDownloadEntryInfo entry) async {
    late final String dirName;
    late final String pageDirName;
    if (entry.ep case final ep?) {
      dirName = 's_${entry.seasonId}';
      pageDirName = ep.episodeId.toString();
    } else if (entry.pageData case final page?) {
      dirName = entry.avid.toString();
      pageDirName = 'c_${page.cid}';
    }
    final pageDir = Directory(
      path.join(await _getDownloadPath(), dirName, pageDirName),
    );
    if (!pageDir.existsSync()) {
      await pageDir.create(recursive: true);
    }
    return pageDir;
  }

  static Future<String> _getDownloadPath() async {
    final dir = Directory(downloadPath);
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    return dir.path;
  }

  Future<void> queueDownload(BiliDownloadEntryInfo entry) {
    return _downloadLock.synchronized(() => _prepareDownload(entry));
  }

  Future<void> _prepareDownload(BiliDownloadEntryInfo entry) async {
    // 条目可能在排队期间被删除：删掉的条目不能再开下载。
    if (!waitDownloadQueue.contains(entry) && !downloadList.contains(entry)) {
      return;
    }
    // 先作废旧的在飞任务：它的每一步 await 之后都会发现代际变了而自行中止。
    final generation = ++_generation;
    await _downloadManager?.cancel(isDelete: false);
    await _audioDownloadManager?.cancel(isDelete: false);
    _downloadManager = null;
    _audioDownloadManager = null;
    if (curDownload.value case final curEntry?) {
      if (curEntry.status.isDownloading) {
        curEntry.status = .pause;
      }
    }

    _curCid = entry.cid;
    // 重新开始：清掉上一次留下的 pause / fail 状态（卡在 pause 会让后续阶段更新被吞）。
    curDownload.value = entry..status = DownloadStatus.wait;
    waitDownloadQueue.refresh();
    await _startDownload(entry, generation);
  }

  Future<bool> downloadDanmaku({
    required BiliDownloadEntryInfo entry,
    bool isUpdate = false,
  }) async {
    final cid = entry.pageData?.cid ?? entry.source?.cid;
    if (cid == null) return false;
    final danmakuFile = File(
      path.join(entry.entryDirPath, PathUtils.danmakuName),
    );
    if (isUpdate ||
        !danmakuFile.existsSync() ||
        !isDanmakuCacheUsable(danmakuFile.lengthSync())) {
      try {
        if (!isUpdate) {
          _updateCurStatus(DownloadStatus.getDanmaku);
        }
        final seg = (entry.totalTimeMilli / DmUtils.segLength).ceil();
        if (seg <= 0) {
          throw StateError('Invalid danmaku segment count: $seg');
        }

        final danmaku = (await DmGrpc.dmSegMobile(
          cid: cid,
          segmentIndex: 1,
        )).data;
        for (var start = 2; start <= seg; start += _maxDanmakuConcurrency) {
          final end = start + _maxDanmakuConcurrency - 1;
          final responses = await Future.wait([
            for (var index = start; index <= seg && index <= end; index++)
              DmGrpc.dmSegMobile(cid: cid, segmentIndex: index),
          ]);
          for (final response in responses) {
            danmaku.elems.addAll(response.data.elems);
          }
          responses.clear();
        }
        // 先写临时文件再 rename，避免进程被杀/断电留下半截 danmaku.pb。
        final tempFile = File('${danmakuFile.path}.tmp');
        await tempFile.writeAsBytes(danmaku.writeToBuffer(), flush: true);
        await tempFile.rename(danmakuFile.path);

        return true;
      } catch (e) {
        if (!isUpdate) {
          _updateCurStatus(DownloadStatus.failDanmaku);
        }
        if (kDebugMode) SmartDialog.showToast(e.toString());
        return false;
      }
    }
    return true;
  }

  Future<bool> _downloadCover({
    required BiliDownloadEntryInfo entry,
  }) async {
    try {
      final filePath = path.join(entry.entryDirPath, PathUtils.coverName);
      if (File(filePath).existsSync()) {
        return true;
      }
      final file = (await CacheManager.manager.getFileFromCache(
        entry.cover,
      ))?.file;
      if (file != null) {
        await file.copy(filePath);
      } else {
        await Request.dio.download(entry.cover, filePath);
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> updateSegments(BiliDownloadEntryInfo entry) {
    if (entry.pageData != null) {
      return updateUgcSegments(entry);
    } else {
      return updatePgcSegmentsAndVolume(entry);
    }
  }

  Future<bool> updateUgcSegments(BiliDownloadEntryInfo entry) async {
    final res = await SponsorBlock.getSkipSegments(
      bvid: entry.bvid,
      cid: entry.pageData!.cid,
    );
    if (res case Success(:final response)) {
      if (response.isNotEmpty) {
        entry.segments = response;
        await _updateBiliDownloadEntryJson(entry);
      }
      return true;
    }
    return false;
  }

  Future<bool> updatePgcSegmentsAndVolume(BiliDownloadEntryInfo entry) async {
    final ep = entry.ep;
    if (ep == null) return false;
    final res = await VideoHttp.videoUrl(
      avid: entry.avid,
      bvid: entry.bvid,
      cid: entry.cid,
      seasonId: entry.seasonId,
      epid: ep.episodeId,
      qn: entry.preferedVideoQuality,
      tryLook: false,
      videoType: switch (ep.from) {
        'pugv' => .pugv,
        _ => .pgc,
      },
      voiceBalance: true,
    );
    if (res case Success(:final response)) {
      bool needsUpdate = false;

      final clipInfoList = response.clipInfoList;
      if (clipInfoList != null && clipInfoList.isNotEmpty) {
        entry.segments = clipInfoList;
        needsUpdate = true;
      }

      final volume = response.volume;
      if (volume != null) {
        entry.volume = volume;
        needsUpdate = true;
      }

      if (needsUpdate) {
        await _updateBiliDownloadEntryJson(entry);
      }
      return true;
    }
    return false;
  }

  Future<bool> updatePlayInfo(BiliDownloadEntryInfo entry) async {
    try {
      final pageData = entry.pageData;
      if (pageData == null) return true;
      final res = await VideoHttp.playInfo(
        bvid: entry.bvid,
        cid: pageData.cid,
      );
      if (res case Success(:final response)) {
        bool needsUpdate = false;

        final viewPoints = response.viewPoints;
        if (viewPoints != null && viewPoints.isNotEmpty) {
          entry.viewPoints = viewPoints;
          needsUpdate = true;
        }

        final subtitles =
            response.subtitle?.subtitles ??
            (!Accounts.main.isLogin
                ? DmGrpc.dmViewToSubtitle(
                    (await DmGrpc.dmView(
                      entry.avid,
                      pageData.cid,
                    )).dataOrNull,
                  )
                : null);

        if (subtitles != null && subtitles.isNotEmpty) {
          entry.subtitles = subtitles
              .map((e) => e.toLocal(entry.entryDirPath))
              .toList();
          needsUpdate = true;
          Future.wait(subtitles.map((sub) => _downloadSubtitle(entry, sub)));
        }

        if (needsUpdate) {
          await _updateBiliDownloadEntryJson(entry);
        }

        return true;
      }
      return false;
    } catch (e, s) {
      if (kDebugMode) debugPrint('$e\n\n$s');
      return false;
    }
  }

  /// 返回是否真的落盘。`subtitleUrl` 可能为 null（旧 `entry.json` 的
  /// `_fromLocal` 版本不存 `subtitle_url`，见 `subtitle.dart`）：那种条目没有
  /// 可下载的地址，直接跳过，不能靠 `subtitleUrl!` 抛异常再被 catch 吞掉 ——
  /// 那样只是把「没地址」伪装成「下载失败」，排查时看不出区别。
  Future<bool> _downloadSubtitle(
    BiliDownloadEntryInfo entry,
    Subtitle sub,
  ) async {
    final subtitleUrl = sub.subtitleUrl;
    if (subtitleUrl == null) return false;
    try {
      final bytes = await SubtitleUtils.getSubtitle(subtitleUrl);
      if (bytes == null) return false;
      final file = File(sub.toPath(entry.entryDirPath));
      if (!file.existsSync()) await file.create(recursive: true);
      file.writeAsBytes(bytes);
      return true;
    } catch (e, s) {
      if (kDebugMode) debugPrint('$e\n\n$s');
      return false;
    }
  }

  Future<bool> updateVolume(BiliDownloadEntryInfo entry) {
    if (entry.pageData != null) {
      return updateUgcVolume(entry);
    } else {
      return updatePgcSegmentsAndVolume(entry);
    }
  }

  Future<bool> updateUgcVolume(BiliDownloadEntryInfo entry) async {
    assert(entry.ep == null);
    final res = await VideoHttp.videoUrl(
      avid: entry.avid,
      bvid: entry.bvid,
      cid: entry.cid,
      qn: entry.preferedVideoQuality,
      tryLook: false,
      videoType: .ugc,
      voiceBalance: true,
    );
    if (res case Success(:final response)) {
      final volume = response.volume;
      if (volume != null) {
        entry.volume = volume;
        await _updateBiliDownloadEntryJson(entry);
      }
      return true;
    }
    return false;
  }

  Future<bool> updateSeasonInfo(
    BiliDownloadEntryInfo entry, {
    bool refresh = false,
  }) {
    if (entry.pageData != null) {
      return updateUgcSeasonInfo(entry, refresh: refresh);
    } else {
      return Future.syncValue(true);
    }
  }

  void refreshIfUpdated(bool isSuccess) {
    if (isSuccess) flagNotifier.refresh();
  }

  Future<bool> updateUgcSeasonInfo(
    BiliDownloadEntryInfo entry, {
    bool refresh = false,
  }) async {
    assert(entry.ep == null);
    try {
      final bvid = entry.bvid;
      final res = await VideoHttp.videoIntro(bvid: bvid);
      if (res case Success(:final response)) {
        if (response.hasSeason) {
          int indexInSeason = 0;
          for (final section in response.ugcSeason!.sections!) {
            for (final episode in section.episodes!) {
              if (episode.bvid == bvid) {
                entry.seasonInfo = response.seasonInfo(indexInSeason);
                await _updateBiliDownloadEntryJson(entry);
                if (refresh) flagNotifier.refresh();
                return true;
              }
              indexInSeason++;
            }
          }
        }
        return true;
      }
    } catch (_) {
      if (kDebugMode) rethrow;
    }
    return false;
  }

  Future<void> _startDownload(
    BiliDownloadEntryInfo entry,
    int generation,
  ) async {
    // 每个 await 之后都要重查归属：期间可能被暂停 / 取消 / 替换。
    bool stale() => !downloadStillOwned(
      generation: generation,
      currentGeneration: _generation,
      currentCid: curDownload.value?.cid,
      entry: entry,
    );

    try {
      if (!await downloadDanmaku(entry: entry)) {
        if (stale()) return;
        if (_failAndAdvance(entry, DownloadStatus.failDanmaku)) nextDownload();
        return;
      }
      if (stale()) return;

      // ugc segments
      if (entry.pageData != null && Pref.enableSponsorBlock) {
        updateUgcSegments(entry);
      }

      _updateCurStatus(DownloadStatus.getPlayUrl);

      final noSegmentBefore = entry.segments == null;
      final noVolumeBefore = entry.volume == null;

      final qaBefore = entry.preferedVideoQuality;
      final mediaFileInfo = await _getMediaFileInfo(entry);
      // 取地址期间用户可能已暂停 / 取消：不能再落盘、不能再开 DownloadManager。
      if (stale()) return;
      if (qaBefore != entry.preferedVideoQuality) waitDownloadQueue.refresh();

      // pgc segments, volume
      if ((noSegmentBefore && entry.segments != null) ||
          (noVolumeBefore && entry.volume != null)) {
        await _updateBiliDownloadEntryJson(entry);
      }

      final videoDir = Directory(path.join(entry.entryDirPath, entry.typeTag));
      if (!videoDir.existsSync()) {
        await videoDir.create(recursive: true);
      }

      final mediaJsonFile = File(path.join(videoDir.path, _indexFile));
      await Future.wait([
        mediaJsonFile.writeAsString(jsonEncode(mediaFileInfo.toJson())),
        _downloadCover(entry: entry),
        if (cachePlayInfo) updatePlayInfo(entry),
      ]);

      // 落盘期间也可能被暂停 / 取消（点暂停时目录刚写到一半）。
      if (stale()) return;

      switch (mediaFileInfo) {
        case Type1 mediaFileInfo:
          final first = mediaFileInfo.segmentList.first;
          _downloadManager = DownloadManager(
            url: first.url,
            path: path.join(videoDir.path, PathUtils.videoNameType1),
            onReceiveProgress: _onReceive,
            onDone: ([Object? error]) => _onDone(error, generation),
          );
          break;
        case Type2 mediaFileInfo:
          _downloadManager = DownloadManager(
            url: mediaFileInfo.video.first.baseUrl,
            path: path.join(videoDir.path, PathUtils.videoNameType2),
            onReceiveProgress: _onReceive,
            onDone: ([Object? error]) => _onDone(error, generation),
          );
          final audio = mediaFileInfo.audio;
          if (audio != null && audio.isNotEmpty) {
            _audioDownloadManager = DownloadManager(
              url: audio.first.baseUrl,
              path: path.join(videoDir.path, PathUtils.audioNameType2),
              onReceiveProgress: null,
              onDone: ([Object? error]) => _onAudioDone(error, generation),
            );
          }
          late final first = mediaFileInfo.video.first;
          entry.pageData
            ?..width = first.width
            ..height = first.height;
          entry.ep
            ?..width = first.width
            ..height = first.height;
          _updateBiliDownloadEntryJson(entry);
          break;
        default:
          break;
      }
    } catch (e, s) {
      if (kDebugMode) {
        debugPrint('get download url error: $e\n\n$s');
      }
      if (stale()) return;
      if (_failAndAdvance(entry, DownloadStatus.failPlayUrl)) nextDownload();
    }
  }

  /// 取播放地址与媒体信息（真实实现走网络，单测可换成 `mediaFileInfoForTest`）。
  Future<BiliDownloadMediaInfo> _getMediaFileInfo(
    BiliDownloadEntryInfo entry,
  ) {
    final override = mediaFileInfoForTest;
    if (override != null) return override(entry);
    return DownloadHttp.getVideoUrl(
      entry: entry,
      ep: entry.ep,
      source: entry.source,
      pageData: entry.pageData,
    );
  }

  /// 单条失败：保留失败标记、把条目挪到队尾（否则它会占住队首把后面全堵死），
  /// 释放当前条目并返回是否应继续下一条。一轮以内每条都失败就返回 false：
  /// 队列明确停下，等用户手动重试，而不是无限跳过。
  bool _failAndAdvance(BiliDownloadEntryInfo entry, DownloadStatus status) {
    entry.status = status;
    curDownload.refresh();
    // 已完成的条目（重新下载失败）不再入队，避免队列里出现「已完成」项。
    if (entry.isCompleted) {
      waitDownloadQueue.remove(entry);
    } else {
      waitDownloadQueue
        ..remove(entry)
        ..add(entry)
        ..refresh();
    }
    _releaseCurrent();
    _consecutiveFailures++;
    if (shouldContinueAfterFailure(
      consecutiveFailures: _consecutiveFailures,
      queueLength: waitDownloadQueue.length,
    )) {
      return true;
    }
    _consecutiveFailures = 0;
    return false;
  }

  /// 释放当前条目：下一次 `_prepareDownload` 才能接手。
  void _releaseCurrent() {
    _curCid = null;
    curDownload.value = null;
    _downloadManager = null;
    _audioDownloadManager = null;
  }

  /// 单测入口：驱动状态更新，用于断言「暂停不被阶段状态覆盖」。
  @visibleForTesting
  void updateCurStatusForTest(DownloadStatus status) =>
      _updateCurStatus(status);

  /// 单测入口：走一次失败路径（不触网、不推进真实下载），返回是否应继续下一条。
  @visibleForTesting
  bool failCurrentForTest(DownloadStatus status) {
    final entry = curDownload.value;
    if (entry == null) return false;
    return _failAndAdvance(entry, status);
  }

  /// 单测入口：直接驱动一次 `_startDownload`。代际由调用方给，才能构造
  /// 「期间已被暂停 / 取消 / 换条目」，断言每个 await 之后的归属守卫。
  @visibleForTesting
  Future<void> startDownloadForTest(
    BiliDownloadEntryInfo entry,
    int generation,
  ) => _startDownload(entry, generation);

  /// 单测入口：驱动一次完成收尾（不经过真实下载），断言写盘失败时条目去向。
  @visibleForTesting
  Future<void> completeDownloadForTest() => _completeDownload();

  /// 单测入口：驱动「视频流结束」的收尾。两个 manager 状态由调用方指定（真实
  /// 路径取 `_downloadManager?.status` / `_audioDownloadManager?.status`）。
  @visibleForTesting
  Future<void> videoDoneForTest({
    DownloadStatus videoManagerStatus = DownloadStatus.completed,
    DownloadStatus? audioManagerStatus,
    Object? error,
  }) => _onVideoDone(
    error,
    _generation,
    videoManagerStatus,
    audioManagerStatus,
  );

  /// 单测入口：驱动「视频流结束」的真实接线，含 `_downloadManager` 缺失时的
  /// 默认状态判定（[videoDoneForTest] 由调用方直接给状态，绕过这一段）。
  @visibleForTesting
  Future<void> onDoneForTest(Object? error) => _onDone(error, _generation);

  /// 单测入口：走一次 `_createDownload`（新建下载的落盘 + 抢占守卫）。
  @visibleForTesting
  Future<void> createDownloadForTest(BiliDownloadEntryInfo entry) =>
      _createDownload(entry);

  /// 单测入口：写一次 `entry.json`，用来验证原子写与串行写。
  @visibleForTesting
  Future<void> writeEntryJsonForTest(BiliDownloadEntryInfo entry) =>
      _updateBiliDownloadEntryJson(entry);

  /// 单测入口：走一次字幕落盘。
  @visibleForTesting
  Future<bool> downloadSubtitleForTest(
    BiliDownloadEntryInfo entry,
    Subtitle sub,
  ) => _downloadSubtitle(entry, sub);

  /// 单测接缝：取播放地址要联网（`DownloadHttp.getVideoUrl`），替换掉才能驱动到
  /// 「取地址之后」的归属守卫；不设置时走真实实现。
  @visibleForTesting
  Future<BiliDownloadMediaInfo> Function(BiliDownloadEntryInfo entry)?
  mediaFileInfoForTest;

  /// 原子写 `entry.json`：先写 `entry.json.tmp`（flush 落盘）再 rename。
  ///
  /// 直接截断写目标文件时，进程被杀 / 断电会留下半截 JSON，下次启动解不开
  /// ⇒ 这条下载的索引丢失（视频文件成孤儿）。JSON 在进锁前序列化，写者之间
  /// 串行，rename 之前的失败不会动目标文件。
  Future<void> _updateBiliDownloadEntryJson(BiliDownloadEntryInfo entry) {
    final json = jsonEncode(entry.toJson());
    final targetPath = path.join(entry.entryDirPath, _entryFile);
    return _entryWriteLock.synchronized(() async {
      final tempFile = File('$targetPath.tmp');
      await tempFile.writeAsString(json, flush: true);
      await tempFile.rename(targetPath);
    });
  }

  void _onReceive(int progress, int total) {
    final entry = curDownload.value;
    // 暂停后旧 manager 可能还有缓冲区的进度回调：不得把状态改回「正在下载」。
    if (entry == null || !entry.status.isDownloading) return;
    if (progress == 0 && total != 0) {
      _updateBiliDownloadEntryJson(entry..totalBytes = total);
    }
    entry
      ..downloadedBytes = progress
      ..status = DownloadStatus.downloading;
    curDownload.refresh();
  }

  Future<void> _onDone(Object? error, int generation) {
    return _onVideoDone(
      error,
      generation,
      // manager 缺失（起流就失败 / 已被释放）时的默认值按成功 / 失败分开：
      // 失败路径上默认成 `pause` 等于谎报「用户按了暂停」——`_onVideoDone`
      // 见到 pause 就直接返回，条目留在队列里但队列不再推进（静默停摆）。
      _downloadManager?.status ??
          (error != null ? DownloadStatus.failDownload : DownloadStatus.pause),
      _audioDownloadManager?.status,
    );
  }

  /// 视频流结束后的收尾。[videoStatus] / [audioStatus] 是生产路径里
  /// `_downloadManager?.status` / `_audioDownloadManager?.status` 的等价物
  /// （单测没有真实 `DownloadManager`，由调用方指定）。
  Future<void> _onVideoDone(
    Object? error,
    int generation,
    DownloadStatus videoStatus,
    DownloadStatus? audioStatus,
  ) async {
    // 代际变了说明期间已经暂停 / 取消 / 换条目：旧任务的收尾不得再动状态，
    // 也不得再推进队列（暂停是用户动作，队列应停在原地）。
    if (generation != _generation) return;

    if (error != null) {
      final status = videoStatus;
      if (status == DownloadStatus.pause) {
        _updateCurStatus(status);
        return;
      }
      final entry = curDownload.value;
      if (entry != null && _failAndAdvance(entry, status)) nextDownload();
      return;
    }

    final status = switch (audioStatus) {
      DownloadStatus.downloading => DownloadStatus.audioDownloading,
      DownloadStatus.failDownload => DownloadStatus.failDownloadAudio,
      _ => videoStatus,
    };
    _updateCurStatus(status);

    if (curDownload.value case final curEntryInfo?) {
      if (status == DownloadStatus.completed) {
        await _completeDownload();
      } else {
        // 音频还没下完（`audioDownloading`）时绝不能把进度拉满：那是假的
        // 100%，还会被写进 entry.json（B2-14）。
        await _updateBiliDownloadEntryJson(curEntryInfo);
      }
    }
  }

  void _onAudioDone(Object? error, int generation) {
    if (generation != _generation) return;
    if (_downloadManager?.status == DownloadStatus.completed) {
      if (error == null) {
        _completeDownload();
      } else {
        final status = _audioDownloadManager?.status ?? DownloadStatus.pause;
        final entry = curDownload.value;
        if (entry != null &&
            _failAndAdvance(
              entry,
              status == DownloadStatus.failDownload
                  ? DownloadStatus.failDownloadAudio
                  : status,
            )) {
          nextDownload();
        }
      }
    }
  }

  Future<void> _completeDownload() async {
    final entry = curDownload.value;
    if (entry == null) {
      return;
    }
    entry
      ..downloadedBytes = entry.totalBytes
      ..isCompleted = true;
    try {
      await _updateBiliDownloadEntryJson(entry);
    } catch (e) {
      // 目录被删 / 磁盘满：写不进索引也不能让条目「凭空消失」（既不在队列也不在
      // 列表里，用户找不回来）。保留失败标记留在队列里，随队列重试。
      if (kDebugMode) debugPrint('write entry.json failed: $e');
      entry.isCompleted = false;
      if (_failAndAdvance(entry, DownloadStatus.failDownload)) {
        nextDownload();
      }
      flagNotifier.refresh();
      return;
    }
    waitDownloadQueue.remove(entry);
    // 按 cid 去重：同一视频在库里只能有一条（否则下载页出现两份）。
    downloadList.removeWhere((e) => e.cid == entry.cid);
    downloadList.insert(0, entry);
    flagNotifier.refresh();
    _releaseCurrent();
    _consecutiveFailures = 0;
    nextDownload();
  }

  void nextDownload() {
    if (waitDownloadQueue.isNotEmpty) {
      queueDownload(waitDownloadQueue.first);
    }
  }

  Future<void> deleteDownload({
    required BiliDownloadEntryInfo entry,
    bool removeList = false,
    bool removeQueue = false,
    bool refresh = true,
    bool downloadNext = true,
  }) async {
    if (removeList) {
      downloadList.remove(entry);
    }
    if (removeQueue) {
      waitDownloadQueue.remove(entry);
    }
    if (curDownload.value?.cid == entry.cid) {
      await cancelDownload(
        isDelete: true,
        downloadNext: downloadNext,
      );
    }
    await deletePageDir(
      groupDirPath: entry.pageDirPath,
      entryDirPath: entry.entryDirPath,
    );
    if (refresh) {
      flagNotifier.refresh();
    }
  }

  /// 删除一组下载（`pageDirPath` 是 avid / 番剧的父目录）。
  ///
  /// 只逐条删各自的页目录：父目录下本服务不认识的东西（例如另一条在飞下载、
  /// 尚未记入队列的残留）不会被递归删掉，同视频其它 P 因此不受影响（B2-07）。
  /// 属于该组的在飞任务先取消（代际 +1 让取弹幕 / 取地址阶段的旧调用自行退出）。
  Future<void> deletePage({
    required String pageDirPath,
    bool refresh = true,
  }) async {
    final entries = {
      ...downloadList.where((e) => e.pageDirPath == pageDirPath),
      ...waitDownloadQueue.where((e) => e.pageDirPath == pageDirPath),
    };
    final hadCurrent = curDownload.value != null;
    for (final entry in entries) {
      await deleteDownload(
        entry: entry,
        removeList: true,
        removeQueue: true,
        refresh: false,
        downloadNext: false,
      );
    }
    final groupDir = Directory(pageDirPath);
    if (groupDir.existsSync() && !await groupDir.lengthGte(1)) {
      await groupDir.tryDel();
    }
    if (refresh) {
      flagNotifier.refresh();
    }
    // 只接手「这一删把自己的在飞任务清掉了」的场景：`hadCurrent && 现在为空`。
    // 当前条目处于 pause/wait 时 `isDownloading == false`，但它仍是用户可见的
    // 当前条目——旧写法会在这里静默恢复用户暂停的队列（Batch5 REVIEW-B5 §P2-1）。
    if (hadCurrent && curDownload.value == null) {
      nextDownload();
    }
  }

  Future<void> cancelDownload({
    required bool isDelete,
    bool downloadNext = true,
  }) async {
    // 作废在飞任务：它的每个 await 之后都会发现代际变了而自行中止。
    _generation++;
    await _downloadManager?.cancel(isDelete: isDelete);
    await _audioDownloadManager?.cancel(isDelete: isDelete);
    _downloadManager = null;
    _audioDownloadManager = null;
    if (!isDelete) {
      final entry = curDownload.value;
      if (entry != null) {
        await _updateBiliDownloadEntryJson(entry);
      }
    }
    if (isDelete) {
      _curCid = null;
      curDownload.value = null;
    } else {
      _updateCurStatus(DownloadStatus.pause);
    }
    if (downloadNext) {
      nextDownload();
    }
  }
}

typedef SetNotifier = Set<VoidCallback>;

extension SetNotifierExt on SetNotifier {
  void refresh() {
    for (final i in this) {
      i();
    }
  }
}
