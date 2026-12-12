import 'dart:async' show Timer, StreamSubscription;
import 'dart:convert' show jsonDecode;
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:piliplusplus/common/widgets/dialog/report.dart';
import 'package:piliplusplus/common/widgets/flutter/text_field/controller.dart';
import 'package:piliplusplus/http/constants.dart';
import 'package:piliplusplus/http/live.dart';
import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/http/video.dart';
import 'package:piliplusplus/models/common/super_chat_type.dart';
import 'package:piliplusplus/models/common/video/base_quality.dart';
import 'package:piliplusplus/models/model_owner.dart';
import 'package:piliplusplus/models_new/live/live_danmaku/danmaku_msg.dart';
import 'package:piliplusplus/models_new/live/live_danmaku/live_emote.dart';
import 'package:piliplusplus/models_new/live/live_dm_info/data.dart';
import 'package:piliplusplus/models_new/live/live_info_by_user/medal.dart';
import 'package:piliplusplus/models_new/live/live_medal_wall/uinfo_medal.dart';
import 'package:piliplusplus/models_new/live/live_room_info_h5/data.dart';
import 'package:piliplusplus/models_new/live/live_room_play_info/codec.dart';
import 'package:piliplusplus/models_new/live/live_room_play_info/stream.dart';
import 'package:piliplusplus/models_new/live/live_superchat/item.dart';
import 'package:piliplusplus/models_new/live/live_trace/data.dart';
import 'package:piliplusplus/pages/common/publish/publish_route.dart';
import 'package:piliplusplus/pages/danmaku/danmaku_model.dart';
import 'package:piliplusplus/pages/fans_medal/controller.dart';
import 'package:piliplusplus/pages/live_room/send_danmaku/view.dart';
import 'package:piliplusplus/pages/video/widgets/header_control.dart';
import 'package:piliplusplus/plugin/pl_player/controller.dart';
import 'package:piliplusplus/plugin/pl_player/models/data_source.dart';
import 'package:piliplusplus/plugin/pl_player/models/play_status.dart';
import 'package:piliplusplus/plugin/pl_player/utils/danmaku_options.dart';
import 'package:piliplusplus/services/logger.dart' show logger;
import 'package:piliplusplus/services/service_locator.dart';
import 'package:piliplusplus/tcp/live.dart';
import 'package:piliplusplus/utils/accounts.dart';
import 'package:piliplusplus/utils/accounts/account.dart';
import 'package:piliplusplus/utils/android/bindings.g.dart';
import 'package:piliplusplus/utils/connectivity_utils.dart';
import 'package:piliplusplus/utils/danmaku_utils.dart';
import 'package:piliplusplus/utils/duration_utils.dart';
import 'package:piliplusplus/utils/extension/get_ext.dart';
import 'package:piliplusplus/utils/extension/iterable_ext.dart';
import 'package:piliplusplus/utils/extension/rx_ext.dart';
import 'package:piliplusplus/utils/global_data.dart';
import 'package:piliplusplus/utils/num_utils.dart';
import 'package:piliplusplus/utils/platform_utils.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:piliplusplus/utils/storage_key.dart';
import 'package:piliplusplus/utils/storage_pref.dart';
import 'package:piliplusplus/utils/theme_utils.dart';
import 'package:piliplusplus/utils/utils.dart';
import 'package:piliplusplus/utils/video_utils.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:collection/collection.dart';
import 'package:easy_debounce/easy_throttle.dart';
import 'package:flutter/foundation.dart'
    show kDebugMode, kReleaseMode, visibleForTesting;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

part 'package:piliplusplus/pages/live_room/controller_mixin/block.dart';
part 'package:piliplusplus/pages/live_room/controller_mixin/data.dart';
part 'package:piliplusplus/pages/live_room/controller_mixin/dm.dart';
part 'package:piliplusplus/pages/live_room/controller_mixin/dm_stream.dart';
part 'package:piliplusplus/pages/live_room/controller_mixin/dm_trim.dart';
part 'package:piliplusplus/pages/live_room/controller_mixin/like.dart';
part 'package:piliplusplus/pages/live_room/controller_mixin/medal.dart';
part 'package:piliplusplus/pages/live_room/controller_mixin/sc.dart';
part 'package:piliplusplus/pages/live_room/controller_mixin/size.dart';
part 'package:piliplusplus/pages/live_room/controller_mixin/time.dart';
part 'package:piliplusplus/pages/live_room/controller_mixin/trace.dart';

const int _kMaxChatCount = 500;
const int _kTrimCount = _kMaxChatCount + 50;
const int _kSafeTrimIndex = 200;

/// 直播取流的代际闸。
///
/// `queryLiveUrl` 的每个 `await` 之后都过一遍：`close()`（退出直播间）或
/// `next()`（换画质/重取等新的一轮）之后，在飞的旧响应作废——不再
/// `setDataSource(isLive: true)` 到全进程单例播放器、不再弹窗。
class LiveUrlGeneration {
  int _gen = 0;
  bool _closed = false;

  /// 开始新一轮取流，返回本轮代际号。
  int next() => ++_gen;

  /// 页面关闭：之后任何在飞的响应都作废。
  void close() => _closed = true;

  /// [gen] 这一轮取流的响应是否已作废。
  bool isStale(int gen) => _closed || gen != _gen;
}

/// 切清晰度后的菜单档位：成功就停在 [requested]（实际值随后由服务端
/// `currentQn` 覆盖），失败则回滚到切换前的 [previous]。
///
/// 不能像旧实现那样失败后仍显示目标档：菜单高亮与在播的流不一致，
/// 且同一档再点会被 `currentQn == qn` 的早退吞掉（F1-15）。
@visibleForTesting
LiveQuality? resolveQnAfterSwitch({
  required LiveQuality? previous,
  required LiveQuality requested,
  required bool success,
}) => success ? requested : previous;

/// [CodecItem.urlInfo] 里除 [primaryIndex] 外的其余 host 拼成的备用 CDN 地址。
///
/// 直播单 host 403 时 `PlPlayerController._rotateCandidate` 要有候选才轮换，
/// 之前 `NetworkSource(backups:)` 恒为空 ⇒ 直接落错误占位（F1-02）。
List<String> liveBackupUrls(CodecItem item, String primary, int primaryIndex) {
  return <String>[
    for (var i = 0; i < item.urlInfo.length; i++)
      if (i != primaryIndex) VideoUtils.getLiveCdnUrl(item, index: i),
  ].where((url) => url != primary).toSet().toList(growable: false);
}

class LiveRoomController extends GetxController
    with
        _LiveDataMixin,
        _LiveSCMixin,
        _LiveTimeMixin,
        _LiveTraceMixin,
        _LiveMedalMixin,
        _LiveBlockMixin,
        _LiveDMMixin,
        _LiveDMTrimMixin,
        _LiveDMStreamMixin,
        _LiveSizeMixin,
        _LiveLikeMixin {
  LiveRoomController(this.heroTag) {
    // 字段初始化跑在构造体之前，这里同步覆盖共享单例上的 `refetchDataSource`，
    // 早于 onInit 的第一次取流 ⇒ 直播期间播放器看到的恢复回调一定是本房间的。
    // 视频页注入的回调（`pages/video/controller.dart:454`）在 [onClose] 复原。
    _prevRefetchDataSource = plPlayerController.refetchDataSource;
    plPlayerController.refetchDataSource = _refetchLiveSource;
  }
  final String heroTag;

  @override
  int roomId = Get.arguments;
  @override
  final plPlayerController = PlPlayerController.getInstance(isLive: true);

  /// 进入直播间前共享播放器上的恢复回调（通常是视频页的），退出时复原。
  Future<DataSource> Function()? _prevRefetchDataSource;

  /// 直播取流的代际闸：每个 `await` 之后都过一遍，关页/新一轮取流后
  /// 在飞的旧响应一律作废。
  final _liveUrlGen = LiveUrlGeneration();

  /// 供测试驱动真实的闸（onClose 关闸 / 迟到响应作废）。
  @visibleForTesting
  LiveUrlGeneration get liveUrlGeneration => _liveUrlGen;

  /// 当前地址的备用 CDN（`url_info` 里除当前 index 外的其余 host）。
  List<String> _liveBackups = const <String>[];

  void startService({bool startDM = true}) {
    _startLiveTimeTimer();
    _startLiveTraceTimer();
    if (startDM) startLiveMsgStream();
  }

  void stopService({bool stopDM = true}) {
    _stopLiveTimeTimer();
    _stopLiveTraceTimer();
    if (stopDM) stopLiveMsgStream();
  }

  @override
  void onInit() {
    super.onInit();
    Future.wait(
      [queryLiveUrl(autoFullScreenFlag: true), queryLiveInfoH5()],
    ).whenComplete(_initLiveTraceIfNeeded);
    if (heartbeat.isLogin && !Pref.historyPause) {
      VideoHttp.roomEntryAction(roomId: roomId);
    }
  }

  /// 当前直播地址 + 备用 CDN；页面已关闭或还没取到地址时返回 null
  /// （迟到的取流结果不得再 `setDataSource(isLive: true)` 到共享单例上）。
  NetworkSource? _liveSource() {
    final url = videoUrl;
    if (isClosed || url == null) {
      return null;
    }
    return NetworkSource(
      videoSource: url,
      audioSource: null,
      backups: _liveBackups,
    );
  }

  Future<void>? playerInit({
    bool autoplay = true,
    bool autoFullScreenFlag = false,
  }) {
    final source = _liveSource();
    if (source == null) {
      return null;
    }
    return plPlayerController.setDataSource(
      source,
      isLive: true,
      autoplay: autoplay,
      isVertical: isPortrait.value,
      autoFullScreenFlag: autoFullScreenFlag,
    );
  }

  /// 错误/看门狗恢复用的重取流回调：注入给共享单例播放器，
  /// `player_error_policy.dart` 的 `recoveryPathFor` 因此对直播走
  /// `RecoveryPath.refetchFromPage`（而不是重开同一失效地址）。
  ///
  /// 直播地址（`UrlInfo.extra` 是带签名的 query）会过期，重开同一地址
  /// 永远救不回来（F1-01）；页面已关闭时抛错，不把别的页面的播放器开成
  /// 本房间的流。
  ///
  /// `initPlayer: false`：只刷新地址，重开由调用方（`refetchAndPlay`）的
  /// `_applyDataSource` 做——否则同一地址会被连开两次（与视频页
  /// `queryVideoUrl(initPlayer: false)` 同一约定）。
  Future<DataSource> _refetchLiveSource() async {
    await queryLiveUrl(initPlayer: false);
    final source = _liveSource();
    if (source == null) {
      throw StateError('直播间已退出或未取到播放地址');
    }
    return source;
  }

  /// [qn] 为本次要请求的清晰度（切清晰度时显式传入）；null 表示沿用
  /// [currentQn]。返回 `true` 表示已取到并在播新地址，失败（含未开播、
  /// 无地址、请求失败）一律返回 `false`，供 [changeQn] 决定是否回滚。
  Future<bool> queryLiveUrl({
    bool autoFullScreenFlag = false,
    bool initPlayer = true,
    LiveQuality? qn,
  }) async {
    final gen = _liveUrlGen.next();
    currentQn.value ??= .fromCode(
      await ConnectivityUtils.isWiFi
          ? Pref.liveQuality
          : Pref.liveQualityCellular,
    );
    if (_liveUrlGen.isStale(gen)) return false;
    final requestQn = qn ?? currentQn.value!;
    final res = await LiveHttp.liveRoomInfo(
      roomId: roomId,
      qn: requestQn.code,
      onlyAudio: plPlayerController.onlyPlayAudio.value,
    );
    if (_liveUrlGen.isStale(gen)) return false;
    if (res case Success(:final response)) {
      if (response.liveStatus != 1) {
        _failToLoadLiveUrl('当前直播间未开播');
        return false;
      }
      final playurl = response.playurlInfo?.playurl;
      if (playurl == null) {
        _failToLoadLiveUrl('无法获取播放地址');
        return false;
      }

      // uid
      ruid = response.uid;

      // roomId
      if (response.roomId case final roomId?) {
        this.roomId = roomId;
      }

      // live time
      liveTime.value = response.liveTime;
      _startLiveTimeTimer();

      isPortrait.value = response.isPortrait ?? false;
      stream = playurl.stream;
      _initStreamIndex();
      await Future.wait([
        ?initLiveUrl(
          streamIndex: streamIndex,
          formatIndex: formatIndex,
          codecIndex: codecIndex,
          liveUrlIndex: liveUrlIndex,
          initPlayer: initPlayer,
        ),
        if (!isLoaded.value && isMainLogin) _fetchBlockRules(),
      ]);
      if (_liveUrlGen.isStale(gen)) return false;
      isLoaded.value = true;
      // 取流成功：撤掉上一次失败的错误占位。
      plPlayerController.lastPlayerError.value = null;
      return true;
    } else {
      _failToLoadLiveUrl(res.toString());
      return false;
    }
  }

  late List<Stream> stream;
  int streamIndex = 0;
  int formatIndex = 0;
  int codecIndex = 0;
  int liveUrlIndex = 0;

  void _initStreamIndex() {
    final pref = Pref.liveStream;
    if (pref != null) {
      try {
        final String protocolName = pref[0];
        final String formatName = pref[1];
        final String codecName = pref[2];
        for (var (i, s) in stream.indexed) {
          if (s.protocolName == protocolName) {
            streamIndex = i;
            for (var (j, f) in s.format.indexed) {
              if (f.formatName == formatName) {
                formatIndex = j;
                for (var (k, c) in f.codec.indexed) {
                  if (c.codecName == codecName) {
                    codecIndex = k;
                    return;
                  }
                }
              }
            }
          }
        }
      } catch (_) {}
    }
  }

  Future<void>? initLiveUrl({
    int streamIndex = 0,
    int formatIndex = 0,
    int codecIndex = 0,
    int liveUrlIndex = 0,
    bool initPlayer = true,
  }) {
    if (isClosed) {
      return null;
    }
    this.streamIndex = streamIndex;
    this.formatIndex = formatIndex;
    this.codecIndex = codecIndex;
    this.liveUrlIndex = liveUrlIndex;

    final CodecItem item = stream
        .getOrFirst(streamIndex)
        .format
        .getOrFirst(formatIndex)
        .codec
        .getOrFirst(codecIndex);
    acceptQnList = item.acceptQn;
    // 以服务端返回的码率为准
    currentQn.value = item.currentQn;
    final primary = VideoUtils.getLiveCdnUrl(item, index: liveUrlIndex);
    videoUrl = primary;
    _liveBackups = liveBackupUrls(item, primary, liveUrlIndex);
    return initPlayer ? playerInit()?.whenComplete(_startSizeSub) : null;
  }

  Future<void> queryLiveInfoH5() async {
    final res = await LiveHttp.liveRoomInfoH5(roomId: roomId);
    if (res case Success(:final response)) {
      roomInfoH5.value = response;
      title.value = response.roomInfo?.title ?? '';
      watchedShow.value = response.watchedShow?.textLarge;
      videoPlayerServiceHandler?.onVideoDetailChange(response, roomId, heroTag);
    } else {
      res.toast();
    }
  }

  /// 取流失败：写入 `lastPlayerError`，由直播页的错误占位（文案 + 「重试」）
  /// 持续可见（关掉对话框后不再是永久黑屏，F1-04）；对话框只负责把原因
  /// 推到用户眼前，其主按钮同样是重试。成功时由 `queryLiveUrl` 清空。
  void _failToLoadLiveUrl(String message) {
    if (isClosed) return;
    plPlayerController.lastPlayerError.value = message;
    _showDialog(message);
  }

  void _showDialog(String title) {
    if (isClosed) {
      return;
    }
    showDialog(
      context: Get.context!,
      builder: (_) => AlertDialog(
        title: Text(title),
        actions: [
          TextButton(
            onPressed: () {
              Get.back();
              queryLiveUrl();
            },
            child: Text(
              '重试',
              style: TextStyle(color: ThemeUtils.theme.colorScheme.primary),
            ),
          ),
          TextButton(
            onPressed: () {
              if (plPlayerController.isDesktopPip) {
                plPlayerController.exitDesktopPip();
              }
              Get
                ..back()
                ..back();
            },
            child: const Text('退出'),
          ),
        ],
      ),
    );
  }

  @override
  void onClose() {
    // 在飞的取流响应全部作废：迟到的 `queryLiveUrl` 不得把本房间的流
    // `setDataSource(isLive: true)` 开进正在被别的页面使用的单例播放器，
    // 也不得用 `Get.context!` 在别的页面弹窗（F1-03）。
    _liveUrlGen.close();
    stopService();
    // 播放器是全进程单例：退出直播间后必须复位直播标记，否则返回视频页后
    // 的点播 403 恢复会误判成直播、只重开同一失效地址。
    plPlayerController.resetToVodSource();
    // 只恢复自己装的回调：既不给单例留下已关闭直播间的闭包，也不剥掉
    // 视频页原本注入的回调（REVIEW-PN P1-1 的劫持面反向）。
    if (plPlayerController.refetchDataSource == _refetchLiveSource) {
      plPlayerController.refetchDataSource = _prevRefetchDataSource;
    }
    super.onClose();
  }

  // 修改画质
  /// 切清晰度，返回本次切换是否成功（达成服务端确认的在播地址）。
  ///
  /// 旧实现先把 [currentQn] 写成目标档、失败不回滚，于是菜单高亮与实际在播
  /// 的流不一致；且同一档再点会被早退吞掉，无法重试（F1-15）。现在失败即把
  /// 高亮回滚到切换前的档位，同一档因此可以再点一次真的重试。
  ///
  /// 回滚只作用于「仍然是本次点击那个档」的情况：[queryLiveUrl] 在代际
  /// 被更晚的一轮作废时也返回 false（用户先点 B 再点 C、下拉刷新、
  /// `_refetchLiveSource` 的迟到响应），那不是「B 切换失败」——无条件回滚会
  /// 把 B 之前的 A 盖到 C 上，或在服务端刚写好 `item.currentQn` 时把它擦掉。
  Future<bool> changeQn(LiveQuality qn) async {
    final previous = currentQn.value;
    if (previous == qn) return true;
    currentQn.value = qn;
    final ok = await queryLiveUrl(qn: qn);
    if (!ok && currentQn.value == qn) {
      currentQn.value = resolveQnAfterSwitch(
        previous: previous,
        requested: qn,
        success: false,
      );
    }
    return ok;
  }

  void toastNotLogin() {
    SmartDialog.showToast('账号未登录');
  }

  void onSendDanmaku([bool fromEmote = false]) {
    if (kReleaseMode && !isMainLogin) {
      toastNotLogin();
      return;
    }
    getUserMedal();
    Get.key.currentState!.push(
      PublishRoute(
        barrierColor: Colors.transparent,
        pageBuilder: (context, animation, secondaryAnimation) {
          return Theme(
            data: ThemeUtils.darkTheme,
            child: LiveSendDmPanel(
              liveRoomController: this,
              items: savedDanmaku,
              autofocus: !fromEmote,
              panelType: fromEmote ? .emoji : .none,
              onSave: (msg) {
                if (msg.isEmpty) {
                  savedDanmaku?.clear();
                  savedDanmaku = null;
                } else {
                  savedDanmaku = msg.toList();
                }
              },
            ),
          );
        },
        transitionDuration: fromEmote
            ? const Duration(milliseconds: 400)
            : PlatformUtils.isDesktop
            ? const Duration(milliseconds: 350)
            : const Duration(milliseconds: 400),
      ),
    );
  }

  void onAtUser(DanmakuMsg item) {
    savedDanmaku = [
      RichTextItem.fromStart(
        '@${item.name} ',
        rawText: item.extra.mid.toString(),
        type: .at,
        id: item.extra.id.toString(),
      ),
    ];
    onSendDanmaku();
  }

  void reportSC(SuperChatItem item) {
    if (!isMainLogin) {
      toastNotLogin();
      return;
    }
    autoWrapReportDialog(
      Get.context!,
      ReportOptions.liveDanmakuReport,
      withContent: ReportOptions.liveDanmakuReportCheck,
      contentRequired: ReportOptions.liveDanmakuReportCheck,
      (reasonType, reasonDesc, banUid) {
        return LiveHttp.superChatReport(
          id: item.id,
          roomId: roomId,
          uid: item.uid,
          msg: item.message,
          reason: ReportOptions.liveDanmakuReport['']![reasonType]!,
          ts: item.ts,
          token: item.token,
        );
      },
    );
  }

  void toggleDanmaku() {
    final newVal = !plPlayerController.enableShowLiveDanmaku.rawValue;
    plPlayerController.enableShowLiveDanmaku.value = newVal;
    if (!plPlayerController.tempPlayerConf) {
      GStorage.setting.put(
        SettingBoxKey.enableShowLiveDanmaku,
        newVal,
      );
    }
  }
}
