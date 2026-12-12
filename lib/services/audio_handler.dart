import 'dart:io' show File, Platform;
import 'dart:ui' show PlatformDispatcher;

import 'package:piliplusplus/common/constants.dart';
import 'package:piliplusplus/grpc/bilibili/app/listener/v1.pb.dart' show DetailItem;
import 'package:piliplusplus/models_new/download/bili_download_entry_info.dart';
import 'package:piliplusplus/models_new/live/live_room_info_h5/data.dart';
import 'package:piliplusplus/models_new/pgc/pgc_info_model/episode.dart';
import 'package:piliplusplus/models_new/video/video_detail/data.dart';
import 'package:piliplusplus/models_new/video/video_detail/page.dart';
import 'package:piliplusplus/pages/common/common_intro_controller.dart';
import 'package:piliplusplus/pages/live_room/controller.dart';
import 'package:piliplusplus/pages/video/introduction/local/controller.dart';
import 'package:piliplusplus/pages/video/introduction/pgc/controller.dart';
import 'package:piliplusplus/pages/video/introduction/ugc/controller.dart';
import 'package:piliplusplus/plugin/pl_player/controller.dart';
import 'package:piliplusplus/plugin/pl_player/models/play_status.dart';
import 'package:piliplusplus/plugin/pl_player/utils/pause_intent.dart';
import 'package:piliplusplus/services/service_locator.dart';
import 'package:piliplusplus/utils/android/bindings.g.dart';
import 'package:piliplusplus/utils/device_utils.dart';
import 'package:piliplusplus/utils/image_utils.dart';
import 'package:piliplusplus/utils/path_utils.dart';
import 'package:piliplusplus/utils/storage_pref.dart';
import 'package:audio_service/audio_service.dart';
import 'package:audio_service_mpris/audio_service_mpris.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:get/get_core/src/get_main.dart';
import 'package:get/get_instance/src/extension_instance.dart';
import 'package:jni/jni.dart' show JStringExtension;
import 'package:path/path.dart' as path;

Future<VideoPlayerServiceHandler> initAudioService() {
  if (Platform.isLinux) {
    AudioServiceMpris.init(
      dBusName: 'com.example.piliplus.audio',
      identity: Constants.appName,
      desktopEntry: 'com.example.piliplus',
      canGoNext: true,
      canGoPrevious: true,
      canPlay: true,
      canPause: true,
      canControl: true,
    );
  }
  return AudioService.init(
    builder: VideoPlayerServiceHandler.new,
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.example.piliplus.audio',
      androidNotificationChannelName: 'Audio Service ${Constants.appName}',
      androidNotificationOngoing: true,
      androidStopForegroundOnPause: true,
      fastForwardInterval: Duration(seconds: 10),
      rewindInterval: Duration(seconds: 10),
      androidNotificationChannelDescription: 'Media notification channel',
      androidNotificationIcon: 'drawable/ic_notification_icon',
    ),
  );
}

/// 播放状态 → 通知栏/锁屏的 `(playing, processingState)`（B2-09）。
///
/// `.paused` 在本仓**不等于用户暂停**：Android 上 mpv 因缓存耗尽进入
/// paused-for-cache 时也发 `playing=false`（`playerStatus = .paused`），
/// 此时 `isBuffering` 为 true。光看缓冲态反推 `playing`（旧写法把
/// `playing` 直接等于 `isBuffering`）会把用户的真暂停也报成「在放」；反过来一律
/// `playing = false` 又会在卡顿时让通知栏按钮变「播放」，并因
/// `androidStopForegroundOnPause` 把前台服务停掉——后台保活在卡顿期间反而
/// 更弱。因此只看**播放意图** [playIntent]（`AudioHandler.isPlaying` 回调；
/// 音频页注入的是 `player.state.playing`，即 play/pause 命令的意图而非
/// mpv 的瞬时状态）：缓冲中且意图仍在放 ⇒ `playing: true`；
/// 没有注入时回落到旧行为（`playing` 等于 `isBuffering`）。
({bool playing, AudioProcessingState processingState}) playbackStateForStatus(
  PlayerStatus status,
  bool isBuffering, {
  bool? playIntent,
}) => switch (status) {
  .completed => (playing: false, processingState: .completed),
  .playing => (
    playing: true,
    processingState: isBuffering ? .buffering : .ready,
  ),
  .paused => (
    playing: isBuffering && (playIntent ?? true),
    processingState: isBuffering ? .buffering : .ready,
  ),
};

typedef _StatusConfig = (
  PlayerStatus status,
  bool isBuffering,
  bool isLive,
  double speed,
);

class VideoPlayerServiceHandler extends BaseAudioHandler with SeekHandler {
  VideoPlayerServiceHandler() {
    // Android 14 dispatches volume keys from the activity straight to the
    // session without checking canHandleVolumeKey(), so a FIXED remote
    // session swallows them there. Only verified to fall back on Android 16.
    if (Platform.isAndroid && DeviceUtils.sdkInt >= 36) {
      final jStr = AndroidHelper.manufacturer();
      if (jStr != null &&
          jStr.toDartString(releaseOriginal: true).toLowerCase() == 'vivo') {
        androidPlaybackInfo.add(
          RemoteAndroidPlaybackInfo(
            volumeControlType: .fixed,
            maxVolume: 100,
            volume: 50,
          ),
        );
      }
    }
  }

  static final List<MediaItem> _item = [];
  bool? _enableBackgroundPlay;

  /// 是否向通知栏推新内容。旧实现是构造期快照的 `bool` 字段：运行期关开关后，
  /// 清理路径被这个陈旧值挡住，通知栏残留上一支（B2-10）。现在按需读 Pref，
  /// 设置页写开关仍走 setter。
  bool get enableBackgroundPlay =>
      _enableBackgroundPlay ??= Pref.enableBackgroundPlay;

  set enableBackgroundPlay(bool value) => _enableBackgroundPlay = value;

  bool Function()? isPlaying;
  Future<void>? Function()? onPlay;
  Future<void>? Function()? onPause;
  Future<void>? Function(Duration position)? onSeek;
  void Function()? onSkipToNext;
  void Function()? onSkipToPrevious;

  @override
  Future<void> play() {
    return onPlay?.call() ??
        PlPlayerController.playIfExists() ??
        Future.syncValue(null);
  }

  @override
  Future<void> pause() {
    // 媒体通知 / 锁屏 / 耳机线控键的暂停按钮是**用户动作**，必须记成
    // `PauseSource.user`：否则看门狗把它当成「卡住」，10s 出「卡住」浮层、
    // 30s 自己把播放拉起来（声音在口袋里响）。
    // 注意与耳机拔出（`audio_session.dart` 的 `becomingNoisy`）区分：那是
    // 系统事件，仍归 `PauseSource.system`。
    //
    // 同时撤销「音频焦点中断结束后自动恢复」的意图：中断期间按暂停必须是
    // 终态。音频页的播放器不在 `PauseIntent` 的账上（`onPause` 直达页面），
    // 只有这个入口能记下用户意图；视频页另由 `pauseIfExists` 置 `userPaused`。
    audioSessionHandler?.onUserPauseRequested();
    return onPause?.call() ??
        PlPlayerController.pauseIfExists(source: PauseSource.user) ??
        Future.syncValue(null);
  }

  CommonIntroController? _findIntroController() {
    final playOwner = PlPlayerController.playOwner;
    if (playOwner != null) {
      final tag = playOwner.tag;
      try {
        return switch (playOwner.type) {
          UgcIntroController _ => Get.find<UgcIntroController>(tag: tag),
          PgcIntroController _ => Get.find<PgcIntroController>(tag: tag),
          LocalIntroController _ => Get.find<LocalIntroController>(tag: tag),
          _ => throw UnimplementedError(playOwner.type.toString()),
        };
      } catch (_) {
        if (kDebugMode) rethrow;
      }
    }
    return null;
  }

  @override
  Future<void> skipToNext() {
    final func = onSkipToNext ?? _findIntroController()?.nextPlay;
    return func == null ? Future.syncValue(null) : Future.sync(func);
  }

  @override
  Future<void> skipToPrevious() {
    final func = onSkipToPrevious ?? _findIntroController()?.prevPlay;
    return func == null ? Future.syncValue(null) : Future.sync(func);
  }

  @override
  Future<void> seek(Duration position) {
    return onSeek?.call(position) ??
        PlPlayerController.seekToIfExists(position) ??
        Future.syncValue(null);
  }

  @override
  Future<dynamic> customAction(String name, [Map<String, dynamic>? extras]) {
    try {
      switch (name) {
        case 'ACTION_DM':
          final tag = PlPlayerController.playOwner!.tag;
          Get.find<LiveRoomController>(tag: tag).toggleDanmaku();
        case 'ACTION_REFRESH':
          final tag = PlPlayerController.playOwner!.tag;
          Get.find<LiveRoomController>(tag: tag).queryLiveUrl();
        default:
      }
    } catch (_) {}
    return Future.syncValue(null);
  }

  void setMediaItem(MediaItem newMediaItem) {
    if (!enableBackgroundPlay) return;
    // if (kDebugMode) {
    //   debugPrint("此时调用栈为：");
    //   debugPrint(newMediaItem);
    //   debugPrint(newMediaItem.title);
    //   debugPrint(StackTrace.current.toString());
    // }
    if (!mediaItem.isClosed) mediaItem.add(newMediaItem);
  }

  Duration? _lastPos;
  _StatusConfig? _lastConfig;
  void onUpdateState(
    PlayerStatus status,
    bool isBuffering,
    bool isLive, {
    required Duration position,
    required double speed,
    String? debugLabel,
  }) {
    if (!enableBackgroundPlay || _item.isEmpty) {
      return;
    }

    if (onPlay != null && debugLabel == 'onVideoPaused') return;

    // 同配置 + 同一秒内重复推送不重复占线；`_lastPos` 曾因只在
    // `if (_lastPos != null)` 内赋值而恒为 null，去重成了死代码（B2-16）。
    final newConfig = (status, isBuffering, isLive, speed);
    final pos = position.inSeconds;
    final lastPos = _lastPos?.inSeconds;
    _lastPos = position;
    if (_lastConfig == newConfig && lastPos != null && pos == lastPos && pos != 0) {
      return;
    }
    _lastConfig = newConfig;

    final (:playing, :processingState) = playbackStateForStatus(
      status,
      isBuffering,
      playIntent: isPlaying?.call(),
    );
    _updateState(
      processingState,
      playing,
      isLive,
      position: position,
      speed: speed,
    );
  }

  void _updateState(
    AudioProcessingState state,
    bool playing,
    bool isLive, {
    required Duration position,
    required double speed,
  }) {
    playbackState.add(
      playbackState.value.copyWith(
        processingState: state,
        updatePosition: position,
        speed: speed,
        controls: [
          if (isLive) _refresh else _rewind,
          if (playing) _pause else _play,
          if (isLive) _dm else _fastForward,
        ],
        playing: playing,
        systemActions: const {.seek},
      ),
    );
    if (Platform.isAndroid &&
        (AndroidHelper.isPipMode ||
            PlPlayerController.instance?.isAutoEnterPip == true)) {
      AndroidHelper.updatePipActions(
        PlatformDispatcher.instance.engineId!,
        isLive,
        playing,
      );
    }
  }

  void onVideoDetailChange(
    dynamic data,
    int cid,
    String herotag, {
    String? artist,
    String? cover,
  }) {
    if (!enableBackgroundPlay) return;
    // if (kDebugMode) {
    //   debugPrint('当前调用栈为：');
    //   debugPrint(StackTrace.current);
    // }
    if (data == null) return;

    Uri getUri(String? cover) => Uri.parse(ImageUtils.safeThumbnailUrl(cover));

    late final id = '$cid$herotag';
    final MediaItem mediaItem;
    switch (data) {
      case VideoDetailData(:final pages):
        if (pages != null && pages.length > 1) {
          final current = pages.firstWhereOrNull((e) => e.cid == cid);
          mediaItem = MediaItem(
            id: id,
            title: current?.part ?? '',
            artist: data.owner?.name,
            duration: Duration(seconds: current?.duration ?? 0),
            artUri: getUri(data.pic),
          );
        } else {
          mediaItem = MediaItem(
            id: id,
            title: data.title ?? '',
            artist: data.owner?.name,
            duration: Duration(seconds: data.duration ?? 0),
            artUri: getUri(data.pic),
          );
        }
      case EpisodeItem():
        mediaItem = MediaItem(
          id: id,
          title: data.showTitle ?? data.longTitle ?? data.title ?? '',
          artist: artist,
          duration: data.from == 'pugv'
              ? Duration(seconds: data.duration ?? 0)
              : Duration(milliseconds: data.duration ?? 0),
          artUri: getUri(data.cover),
        );
      case RoomInfoH5Data():
        mediaItem = MediaItem(
          id: id,
          title: data.roomInfo?.title ?? '',
          artist: data.anchorInfo?.baseInfo?.uname,
          artUri: getUri(data.roomInfo?.cover),
          isLive: true,
        );
      case Part():
        mediaItem = MediaItem(
          id: id,
          title: data.part ?? '',
          artist: artist,
          duration: Duration(seconds: data.duration ?? 0),
          artUri: getUri(cover),
        );
      case DetailItem(:final arc):
        mediaItem = MediaItem(
          id: id,
          title: arc.title,
          artist: data.owner.name,
          duration: Duration(seconds: arc.duration.toInt()),
          artUri: getUri(arc.cover),
        );
      case BiliDownloadEntryInfo():
        final coverFile = File(
          path.join(data.entryDirPath, PathUtils.coverName),
        );
        final uri = coverFile.existsSync()
            ? coverFile.absolute.uri
            : getUri(data.cover);
        mediaItem = MediaItem(
          id: id,
          title: data.showTitle,
          artist: data.ownerName,
          duration: Duration(milliseconds: data.totalTimeMilli),
          artUri: uri,
        );
      default:
        return;
    }
    _item.add(mediaItem);
    setMediaItem(mediaItem);
  }

  void onVideoDetailDispose(String herotag) {
    _item.removeWhere((item) => item.id.endsWith(herotag));
    if (_item.isEmpty) {
      // 视频页正常退出后不能只把 `_item` 变空：通知栏会停在上一支的
      // title/封面与 `.ready`（B2-19）。清到底，和音频页 `clearIfNeeded` 对齐。
      clear();
      return;
    }
    setMediaItem(_item.last);
    playbackState.add(
      playbackState.value.copyWith(processingState: .ready, playing: false),
    );
  }

  void clearIfNeeded() {
    if (_item.isEmpty) clear();
  }

  /// 清理路径不再受 [enableBackgroundPlay] 守卫：那个开关只决定「要不要推新
  /// 内容」，关掉它恰恰是必须把通知栏清干净的时候（B2-10）。
  void clear() {
    mediaItem.add(null);
    _item.clear();
    _lastPos = null;
    _lastConfig = null;
    /**
     * if (playbackState.processingState == AudioProcessingState.idle &&
            previousState?.processingState != AudioProcessingState.idle) {
          await AudioService._stop();
        }
     */
    if (playbackState.value.processingState == .idle) {
      playbackState.add(PlaybackState(processingState: .completed));
    }
    playbackState.add(PlaybackState(processingState: .idle));
  }
}

const _refresh = MediaControl(
  androidIcon: 'drawable/ic_player_refresh',
  label: 'Refresh',
  action: .custom,
  customAction: CustomMediaAction(name: 'ACTION_REFRESH'),
);

const _dm = MediaControl(
  androidIcon: 'drawable/ic_state_danmaku',
  label: 'Danmaku',
  action: .custom,
  customAction: CustomMediaAction(name: 'ACTION_DM'),
);

const _play = MediaControl(
  androidIcon: 'drawable/ic_player_play',
  label: 'Play',
  action: .play,
);

const _pause = MediaControl(
  androidIcon: 'drawable/ic_player_pause',
  label: 'Pause',
  action: .pause,
);

const _rewind = MediaControl(
  androidIcon: 'drawable/ic_player_rewind_10s',
  label: 'Rewind',
  action: .rewind,
);

const _fastForward = MediaControl(
  androidIcon: 'drawable/ic_player_fast_forward_10s',
  label: 'Fast Forward',
  action: .fastForward,
);
