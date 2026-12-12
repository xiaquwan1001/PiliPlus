import 'package:piliplusplus/common/widgets/badge.dart';
import 'package:piliplusplus/models/common/video/base_quality.dart';
import 'package:piliplusplus/models/common/video/video_type.dart';
import 'package:piliplusplus/models/video/play/url.dart' show Volume;
import 'package:piliplusplus/models_new/download/download_info.dart';
import 'package:piliplusplus/models_new/sponsor_block/segment_item.dart';
import 'package:piliplusplus/models_new/video/video_play_info/subtitle.dart';
import 'package:piliplusplus/models_new/video/video_play_info/view_point.dart';
import 'package:piliplusplus/pages/common/multi_select/base.dart'
    show MultiSelectData;
import 'package:piliplusplus/utils/page_utils.dart';
import 'package:piliplusplus/utils/parse_int.dart';
import 'package:piliplusplus/utils/path_utils.dart';
import 'package:piliplusplus/utils/platform_utils.dart';
import 'package:piliplusplus/utils/utils.dart';
import 'package:get/route_manager.dart';
import 'package:material_ui/material_ui.dart';

int downloadEntrySort(BiliDownloadEntryInfo a, BiliDownloadEntryInfo b) {
  return a.sortKey.compareTo(b.sortKey);
}

// `entry.json` 会在磁盘上跨版本存活：旧版本写的文件可能缺键（新加字段不存
// 在）或类型漂移（`"total_bytes": "1234"`）。缺键只能让**那个字段**回默认值，
// 不能让整条缓存抛 `TypeError` —— `_readDownloadDirectory` 会把抛异常的条目
// 当损坏文件改名 `.broken`（`lib/services/download/download_service.dart:200`），
// 那条离线缓存从此永久读不回来。所以 fromJson 一律走下面这层宽松取值。

/// 数字或数字字符串 → int；其它（null / bool / 不可解析字符串）→ null。
int? _int(dynamic value) => safeToInt(value);

/// bool、0/1 数字、`"true"`/`"false"`/`"1"`/`"0"` → bool；其它 → null。
bool? _bool(dynamic value) => switch (value) {
  bool v => v,
  num v => v != 0,
  String v => v == 'true' || v == '1',
  _ => null,
};

/// String 原样；数字 / bool 等用 `toString()` 兜底；null → null。
String? _str(dynamic value) => value == null ? null : '$value';

/// 嵌套对象：不是 Map 就当缺失（旧文件里 `discriminator` 漂成 String 时）。
T? _parse<T>(dynamic value, T Function(Map<String, dynamic>) parse) =>
    value is Map ? parse(Map<String, dynamic>.from(value)) : null;

class BiliDownloadEntryInfo with MultiSelectData {
  int mediaType;
  bool hasDashAudio;
  bool isCompleted;
  int totalBytes;
  int downloadedBytes;
  final String title;
  String? typeTag;
  final String cover;
  int? videoQuality;
  int preferedVideoQuality;

  /// 缓存时选择的音质，null 表示跟随设置中的默认音质
  int? preferedAudioQuality;
  String qualityPithyDescription;
  final int guessedTotalBytes;
  int totalTimeMilli;
  final int danmakuCount;
  final int timeUpdateStamp;
  final int timeCreateStamp;
  final bool canPlayInAdvance;
  bool interruptTransformTempFile;
  final int avid;
  final int? spid;
  final String bvid;
  final int? ownerId;
  final String? ownerName;
  PageInfo? pageData;
  final String? seasonId; // pgc
  final SourceInfo? source;
  EpInfo? ep;
  List<SegmentItemModel>? segments;
  SeasonInfo? seasonInfo;
  List<Subtitle>? subtitles;
  List<ViewPoint>? viewPoints;
  Volume? volume;

  late String pageDirPath;
  late String entryDirPath;
  late DownloadStatus status = .wait;

  int get cid => source?.cid ?? pageData!.cid;

  String get pageId => seasonId ?? avid.toString();

  int get sortKey => ep?.sortIndex ?? pageData!.page;

  String get showTitle {
    if (pageData case PageInfo(:final part)) {
      return part != null && part.isNotEmpty ? part : title;
    }
    if (ep case final ep?) {
      return ep.showTitle ?? '${ep.index} ${ep.indexTitle}';
    }
    return title;
  }

  Widget get qaBadge => PBadge(
    text: videoQuality != null
        ? VideoQuality.safeFromCode(videoQuality!)?.shortDesc ??
              qualityPithyDescription
        : qualityPithyDescription,
    right: 6.0,
    top: 6.0,
    type: .gray,
  );

  DownloadPageInfo toDownloadPageInfo(String pageId, {int? sortKey}) =>
      DownloadPageInfo(
        pageId: pageId,
        dirPath: pageDirPath,
        title: title,
        cover: cover,
        sortKey: sortKey ?? this.sortKey,
        seasonType: ep?.seasonType,
        entries: [this],
      );

  Widget moreBtn(ColorScheme colorScheme) => SizedBox(
    width: 29,
    height: 29,
    child: PopupMenuButton(
      padding: EdgeInsets.zero,
      position: PopupMenuPosition.under,
      icon: Icon(
        Icons.more_vert_outlined,
        color: colorScheme.outline,
        size: 18,
      ),
      itemBuilder: (_) => [
        PopupMenuItem(
          height: 38,
          child: const Text('查看详情页', style: TextStyle(fontSize: 13)),
          onTap: () {
            if (ep case final ep?) {
              if (ep.from == VideoType.pugv.name) {
                PageUtils.viewPugv(
                  seasonId: seasonId,
                  epId: ep.episodeId,
                );
              } else {
                PageUtils.viewPgc(
                  seasonId: seasonId,
                  epId: ep.episodeId,
                );
              }
              return;
            }
            PageUtils.toVideoPage(
              aid: avid,
              bvid: bvid,
              cid: cid,
              epId: ep?.episodeId,
              title: title,
              cover: cover,
              isVertical: pageData?.isVertical ?? false,
            );
          },
        ),
        if (PlatformUtils.isDesktop)
          PopupMenuItem(
            height: 38,
            child: const Text('打开本地文件夹', style: TextStyle(fontSize: 13)),
            onTap: () => PathUtils.openDir(entryDirPath),
          )
        else
          PopupMenuItem(
            height: 38,
            child: const Text('复制缓存路径', style: TextStyle(fontSize: 13)),
            onTap: () => Utils.copyText(entryDirPath),
          ),
        if (ownerId case final mid?)
          PopupMenuItem(
            height: 38,
            child: Text(
              '访问${ownerName != null ? '：$ownerName' : '用户主页'}',
              style: const TextStyle(fontSize: 13),
            ),
            onTap: () => Get.toNamed('/member?mid=$mid'),
          ),
      ],
    ),
  );

  BiliDownloadEntryInfo({
    this.mediaType = 1,
    this.hasDashAudio = false,
    required this.isCompleted,
    required this.totalBytes,
    required this.downloadedBytes,
    required this.title,
    this.typeTag,
    required this.cover,
    this.videoQuality,
    required this.preferedVideoQuality,
    this.preferedAudioQuality,
    this.qualityPithyDescription = '',
    required this.guessedTotalBytes,
    required this.totalTimeMilli,
    required this.danmakuCount,
    this.timeUpdateStamp = 0,
    this.timeCreateStamp = 0,
    this.canPlayInAdvance = false,
    this.interruptTransformTempFile = false,
    required this.avid,
    this.spid,
    required this.bvid,
    this.ownerId,
    this.ownerName,
    this.pageData,
    this.seasonId,
    this.source,
    this.ep,
    this.segments,
    this.seasonInfo,
    this.subtitles,
    this.viewPoints,
    this.volume,
  });

  factory BiliDownloadEntryInfo.fromJson(
    Map<String, dynamic> json,
    String entryDirPath,
  ) => BiliDownloadEntryInfo(
    mediaType: _int(json['media_type']) ?? 1,
    hasDashAudio: _bool(json['has_dash_audio']) ?? false,
    isCompleted: _bool(json['is_completed']) ?? false,
    totalBytes: _int(json['total_bytes']) ?? 0,
    downloadedBytes: _int(json['downloaded_bytes']) ?? 0,
    title: _str(json['title']) ?? '',
    typeTag: _str(json['type_tag']),
    cover: _str(json['cover']) ?? '',
    videoQuality: _int(json['video_quality']),
    preferedVideoQuality: _int(json['prefered_video_quality']) ?? 0,
    preferedAudioQuality: _int(json['prefered_audio_quality']),
    qualityPithyDescription: _str(json['quality_pithy_description']) ?? '',
    guessedTotalBytes: _int(json['guessed_total_bytes']) ?? 0,
    totalTimeMilli: _int(json['total_time_milli']) ?? 0,
    danmakuCount: _int(json['danmaku_count']) ?? 0,
    timeUpdateStamp: _int(json['time_update_stamp']) ?? 0,
    timeCreateStamp: _int(json['time_create_stamp']) ?? 0,
    canPlayInAdvance: _bool(json['can_play_in_advance']) ?? false,
    interruptTransformTempFile:
        _bool(json['interrupt_transform_temp_file']) ?? false,
    avid: _int(json['avid']) ?? 0,
    spid: _int(json['spid']),
    bvid: _str(json['bvid']) ?? '',
    ownerId: _int(json['owner_id']),
    ownerName: _str(json['owner_name']),
    pageData: _parse(json['page_data'], PageInfo.fromJson),
    seasonId: _str(json['season_id']),
    source: _parse(json['source'], SourceInfo.fromJson),
    ep: _parse(json['ep'], EpInfo.fromJson),
    segments: SegmentItemModel.fromCache(json['segments']),
    seasonInfo: _parse(json['season_info'], SeasonInfo.fromJson),
    subtitles: LocalSubtitle.fromCache(json['subtitles'], entryDirPath),
    viewPoints: ViewPoint.fromCache(json['view_points']),
    volume: .fromCache(json['volume']),
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'media_type': mediaType,
    'has_dash_audio': hasDashAudio,
    'is_completed': isCompleted,
    'total_bytes': totalBytes,
    'downloaded_bytes': downloadedBytes,
    'title': title,
    'type_tag': ?typeTag,
    'cover': cover,
    'video_quality': ?videoQuality,
    'prefered_video_quality': preferedVideoQuality,
    'prefered_audio_quality': ?preferedAudioQuality,
    'quality_pithy_description': qualityPithyDescription,
    'guessed_total_bytes': guessedTotalBytes,
    'total_time_milli': totalTimeMilli,
    'danmaku_count': danmakuCount,
    'time_update_stamp': timeUpdateStamp,
    'time_create_stamp': timeCreateStamp,
    'can_play_in_advance': canPlayInAdvance,
    'interrupt_transform_temp_file': interruptTransformTempFile,
    'avid': avid,
    'spid': ?spid,
    'bvid': bvid,
    'owner_id': ownerId,
    'owner_name': ownerName,
    'page_data': ?pageData?.toJson(),
    'season_id': ?seasonId,
    'source': ?source?.toJson(),
    'ep': ?ep?.toJson(),
    'segments': ?segments?.map((e) => e.toJson()).toList(),
    'season_info': ?seasonInfo?.toJson(),
    'subtitles': ?subtitles?.map((e) => e.toJson()).toList(),
    'view_points': ?viewPoints?.map((e) => e.toJson()).toList(),
    'volume': ?volume?.toJson(),
  };

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other is BiliDownloadEntryInfo) {
      return cid == other.cid;
    }
    return false;
  }

  @override
  int get hashCode => cid.hashCode;
}

class SeasonInfo {
  final int index;
  final int id;
  final String title;
  final String cover;
  final int mid;
  final String uname;

  SeasonInfo({
    required this.index,
    required this.id,
    required this.title,
    required this.cover,
    required this.mid,
    required this.uname,
  });

  factory SeasonInfo.fromJson(Map<String, dynamic> json) => SeasonInfo(
    index: _int(json['index']) ?? 0,
    id: _int(json['id']) ?? 0,
    title: _str(json['title']) ?? '',
    cover: _str(json['cover']) ?? '',
    mid: _int(json['mid']) ?? 0,
    uname: _str(json['uname']) ?? '',
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'index': index,
    'id': id,
    'title': title,
    'cover': cover,
    'mid': mid,
    'uname': uname,
  };

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other is SeasonInfo) {
      return id == other.id;
    }
    return false;
  }

  @override
  int get hashCode => id.hashCode;
}

class PageInfo {
  final int cid;
  final int page;
  final String? from;
  final String? part;
  final String? vid;
  final bool hasAlias;
  final int tid;
  int width;
  int height;
  final int rotate;
  final String? downloadTitle;
  final String? downloadSubtitle;

  bool get cacheWidth => width <= height;

  bool get isVertical => rotate == 1 ? width > height : height > width;

  PageInfo({
    required this.cid,
    required this.page,
    this.from,
    this.part,
    this.vid,
    required this.hasAlias,
    required this.tid,
    this.width = 0,
    this.height = 0,
    this.rotate = 0,
    this.downloadTitle,
    this.downloadSubtitle,
  });

  factory PageInfo.fromJson(Map<String, dynamic> json) => PageInfo(
    cid: _int(json['cid']) ?? 0,
    page: _int(json['page']) ?? 0,
    from: _str(json['from']),
    part: _str(json['part']),
    vid: _str(json['vid']),
    hasAlias: _bool(json['has_alias']) ?? false,
    tid: _int(json['tid']) ?? 0,
    width: _int(json['width']) ?? 0,
    height: _int(json['height']) ?? 0,
    rotate: _int(json['rotate']) ?? 0,
    downloadTitle: _str(json['download_title']),
    downloadSubtitle: _str(json['download_subtitle']),
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'cid': cid,
    'page': page,
    'from': ?from,
    'part': ?part,
    'vid': ?vid,
    'has_alias': hasAlias,
    'tid': tid,
    'width': width,
    'height': height,
    'rotate': rotate,
    'download_title': downloadTitle,
    'download_subtitle': downloadSubtitle,
  };
}

class SourceInfo {
  final int avId;
  final int cid;

  SourceInfo({
    required this.avId,
    required this.cid,
  });

  factory SourceInfo.fromJson(Map<String, dynamic> json) => SourceInfo(
    avId: _int(json['av_id']) ?? 0,
    cid: _int(json['cid']) ?? 0,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'av_id': avId,
    'cid': cid,
  };
}

class EpInfo {
  final int avId;
  final int page;
  final int danmaku;
  final String cover;
  final int episodeId;
  final String index;
  final String indexTitle;
  final String? showTitle;
  final String from;
  final int seasonType;
  int width;
  int height;
  final int rotate;
  final String link;
  final String bvid;
  final int sortIndex;

  EpInfo({
    required this.avId,
    required this.page,
    required this.danmaku,
    required this.cover,
    required this.episodeId,
    required this.index,
    required this.indexTitle,
    this.showTitle,
    required this.from,
    required this.seasonType,
    required this.width,
    required this.height,
    required this.rotate,
    this.link = '',
    this.bvid = '',
    this.sortIndex = 0,
  });

  factory EpInfo.fromJson(Map<String, dynamic> json) => EpInfo(
    avId: _int(json['av_id']) ?? 0,
    page: _int(json['page']) ?? 0,
    danmaku: _int(json['danmaku']) ?? 0,
    cover: _str(json['cover']) ?? '',
    episodeId: _int(json['episode_id']) ?? 0,
    index: _str(json['index']) ?? '',
    indexTitle: _str(json['index_title']) ?? '',
    showTitle: _str(json['show_title']),
    from: _str(json['from']) ?? '',
    seasonType: _int(json['season_type']) ?? 0,
    width: _int(json['width']) ?? 0,
    height: _int(json['height']) ?? 0,
    rotate: _int(json['rotate']) ?? 0,
    link: _str(json['link']) ?? '',
    bvid: _str(json['bvid']) ?? '',
    sortIndex: _int(json['sort_index']) ?? 0,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'av_id': avId,
    'page': page,
    'danmaku': danmaku,
    'cover': cover,
    'episode_id': episodeId,
    'index': index,
    'index_title': indexTitle,
    'show_title': showTitle,
    'from': from,
    'season_type': seasonType,
    'width': width,
    'height': height,
    'rotate': rotate,
    'link': link,
    'bvid': bvid,
    'sort_index': sortIndex,
  };
}

enum DownloadStatus {
  downloading('正在下载'),
  audioDownloading('正在下载音频'),
  getDanmaku('获取弹幕'),
  getPlayUrl('获取播放地址'),
  //
  completed('下载完成'),
  failDownload('下载失败'),
  failDownloadAudio('音频下载失败'),
  failDanmaku('获取弹幕失败'),
  failPlayUrl('获取播放地址失败'),
  pause('暂停中'),
  wait('等待中'),
  ;

  final String message;
  const DownloadStatus(this.message);

  bool get isDownloading => index <= 3;
}
