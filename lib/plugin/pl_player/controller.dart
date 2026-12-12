import 'dart:async' show StreamSubscription, Timer;
import 'dart:convert' show ascii, utf8;
import 'dart:io' show Platform;
import 'dart:math' show max, min;
import 'dart:ui' as ui;

import 'package:piliplusplus/common/assets.dart';
import 'package:piliplusplus/http/browser_ua.dart';
import 'package:piliplusplus/http/constants.dart';
import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/http/video.dart';
import 'package:piliplusplus/models/common/account_type.dart';
import 'package:piliplusplus/models/common/audio_normalization.dart';
import 'package:piliplusplus/models/common/super_resolution_type.dart';
import 'package:piliplusplus/models/common/video/video_type.dart';
import 'package:piliplusplus/models/user/danmaku_rule.dart';
import 'package:piliplusplus/models/video/play/url.dart';
import 'package:piliplusplus/models_new/video/video_shot/data.dart';
import 'package:piliplusplus/pages/danmaku/danmaku_model.dart';
import 'package:piliplusplus/pages/sponsor_block/block_mixin.dart';
import 'package:piliplusplus/plugin/pl_player/models/data_source.dart';
import 'package:piliplusplus/plugin/pl_player/models/data_status.dart';
import 'package:piliplusplus/plugin/pl_player/models/double_tap_type.dart';
import 'package:piliplusplus/plugin/pl_player/models/duration.dart';
import 'package:piliplusplus/plugin/pl_player/models/fullscreen_mode.dart';
import 'package:piliplusplus/plugin/pl_player/models/heart_beat_type.dart';
import 'package:piliplusplus/plugin/pl_player/models/play_repeat.dart';
import 'package:piliplusplus/plugin/pl_player/models/play_status.dart';
import 'package:piliplusplus/plugin/pl_player/models/video_fit_type.dart';
import 'package:piliplusplus/plugin/pl_player/utils/danmaku_options.dart';
import 'package:piliplusplus/plugin/pl_player/utils/error_placeholder.dart';
import 'package:piliplusplus/plugin/pl_player/utils/error_report_gate.dart';
import 'package:piliplusplus/plugin/pl_player/utils/fullscreen.dart';
import 'package:piliplusplus/plugin/pl_player/utils/load_stats.dart';
import 'package:piliplusplus/plugin/pl_player/utils/pause_intent.dart';
import 'package:piliplusplus/plugin/pl_player/utils/play_candidates.dart';
import 'package:piliplusplus/plugin/pl_player/utils/player_error_policy.dart';
import 'package:piliplusplus/plugin/pl_player/utils/recovery_presence.dart';
import 'package:piliplusplus/plugin/pl_player/utils/serial_gate.dart';
import 'package:piliplusplus/plugin/pl_player/utils/watchdog.dart';
import 'package:piliplusplus/services/service_locator.dart';
import 'package:piliplusplus/utils/accounts.dart';
import 'package:piliplusplus/utils/android/android_helper.dart';
import 'package:piliplusplus/utils/android/bindings.g.dart';
import 'package:piliplusplus/utils/asset_utils.dart';
import 'package:piliplusplus/utils/desktop/window_controller.dart';
import 'package:piliplusplus/utils/device_utils.dart';
import 'package:piliplusplus/utils/duration_utils.dart';
import 'package:piliplusplus/utils/extension/box_ext.dart';
import 'package:piliplusplus/utils/extension/native_geometry_ext.dart';
import 'package:piliplusplus/utils/extension/num_ext.dart';
import 'package:piliplusplus/utils/feed_back.dart';
import 'package:piliplusplus/utils/image_utils.dart';
import 'package:piliplusplus/utils/ios/pip_helper.dart';
import 'package:piliplusplus/utils/page_utils.dart';
import 'package:piliplusplus/utils/path_utils.dart';
import 'package:piliplusplus/utils/platform_utils.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:piliplusplus/utils/storage_key.dart';
import 'package:piliplusplus/utils/storage_pref.dart';
import 'package:piliplusplus/utils/utils.dart';
import 'package:piliplusplus/utils/video_utils.dart';
import 'package:archive/archive.dart' show getCrc32;
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/foundation.dart' show kDebugMode, visibleForTesting;
import 'package:flutter/services.dart'
    show DeviceOrientation, HapticFeedback, KeyDownEvent;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_volume_controller/flutter_volume_controller.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:native_device_orientation/native_device_orientation.dart';
import 'package:nativeapi/nativeapi.dart' as nativeapi show Size, Rectangle;
import 'package:path/path.dart' as path;
import 'package:screen_brightness_platform_interface/screen_brightness_platform_interface.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:window_manager/window_manager.dart';

typedef PlayCallback = Future<void>? Function();
typedef PlayOwner = ({String tag, Type? type});

/// 退避重试醒来时是否仍应执行：调度时的媒体代际必须仍是当前代际。
///
/// 换片/换清晰度/重开当前 media 都会推进代际，旧的 `_retryTimer` 即使漏取消
/// 也不许把 refetch/open 打到新会话上（否则双开或重开错源）。
bool shouldRetryNow(int scheduledGeneration, int currentGeneration) =>
    scheduledGeneration == currentGeneration;

class PlPlayerController with BlockConfigMixin, AudioNormalizationMixin {
  Player? _videoPlayerController;
  VideoController? _videoController;

  static PlPlayerController? _instance;

  /// 测试注入：替代 `_videoPlayerController.pause()`。生产环境恒为 null，
  /// 离线单测用它驱动 [pauseIfExists] 的真实接线（P2-2a / B2-01）：
  /// 缓冲期（`playerStatus == .paused`）的通知栏/拔耳机暂停必须真的落到
  /// 播放器，且 `_pauseIntent` 记账早于这个 await。
  @visibleForTesting
  static Future<void> Function()? debugPausePlayer;

  /// 测试可读写的 `_pauseIntent`（`userPaused` 的唯一来源）。生产代码不读它，
  /// 仅供离线单测在用例间复位意图位。
  @visibleForTesting
  PauseIntent get debugPauseIntent => _pauseIntent;

  PlayerStatus playerStatus = .paused;

  final Rx<DataStatus> dataStatus = Rx(.none);

  /// 最近一次用户可见的播放错误（UI 错误占位/浮层文案），null 表示正常。
  final Rx<String?> lastPlayerError = Rx<String?>(null);

  /// 重新解析播放地址的回调，由视频详情页注入。
  ///
  /// 返回包含最新地址的 [DataSource]；为 null 时 [refetchAndPlay]
  /// 退化为重开当前 media。
  Future<DataSource> Function()? refetchDataSource;

  Duration? seekToPos;
  bool hasToasted = false;
  final RxBool isSeeking = false.obs;

  final RxInt position = RxInt(0);
  final RxInt seekPosition = RxInt(0);
  int get progress =>
      isSeeking.value && hoverDx == null ? seekPosition.value : position.value;

  int get positionInMilliseconds =>
      videoPlayerController?.state.position.inMilliseconds ?? 0;

  final RxInt buffered = RxInt(0);

  /// 网络读取速率（字节/秒），来自 mpv `cache-speed`
  /// （即 `demuxer-cache-state/raw-input-rate`，1 秒窗口）。
  final RxInt loadSpeedBps = RxInt(0);

  /// 连续无进度的秒数（缓冲进度与播放位置都不前进）。
  final RxInt stallSeconds = RxInt(0);

  /// 由当前速率估算的「恢复播放还需多久」，null 表示不可估。
  final Rx<Duration?> stallEta = Rx<Duration?>(null);

  /// 卡住超过该时长才在加载浮层上给出估计等待（需求：30s）。
  static const int stallHintSeconds = 30;

  /// 用户主动暂停过（[PauseIntent] 维护），看门狗只看它。
  ///
  /// 不能读 `playerStatus.isPlaying`：Android 上 mpv 因缓存耗尽进入
  /// paused-for-cache 时会发 `playing=false`（`stream.playing` → `.paused`），
  /// 那是「网络/缓存不推进」而非用户意图；旧实现据此清零卡住计数，
  /// 真机断网时画面冻住 105s 也没有任何浮层与自动恢复。
  ///
  /// 也不能把系统暂停（生命周期、音频焦点、耳机拔出、内部重开）记进来：
  /// 真机切飞行模式时这些路径会发一次 `pause()`，旧实现据 `notify` 默认值
  /// 记成用户暂停，看门狗就不再计数（vivo 17:16:48 日志里
  /// `playing=false` 且 `userPaused=true`）。
  final _pauseIntent = PauseIntent();

  /// 用户此刻是否表达过「别放了」。音频焦点中断的恢复判定要读它：中断期间
  /// 用户按暂停后，`end` 不得自动续播。
  bool get userPaused => _pauseIntent.userPaused;

  /// 用户没暂停、位置已连续 [PlayerErrorPolicy.hintStallSeconds] 秒不前进：
  /// 浮层必须显示。Android 缓存暂停时 `playerStatus.isPlaying` 是 false，
  /// 旧的 `isBuffering && isPlaying` 渲染条件在真机断网时恒假。
  bool get stalledWhilePlaying =>
      !userPaused &&
      stallSeconds.value >= PlayerErrorPolicy.hintStallSeconds;

  Timer? _loadStatsTimer;

  final RxInt duration = RxInt(0);

  int durationInMilliseconds = 0;

  void updateDuration(Duration value) {
    duration.value = value.inSeconds;
    durationInMilliseconds = value.inMilliseconds;
  }

  int _playerCount = 0;

  late double lastPlaybackSpeed = 1.0;
  final RxDouble _playbackSpeed = Pref.playSpeedDefault.obs;
  late final RxDouble _longPressSpeed = Pref.longPressSpeedDefault.obs;

  final RxDouble volume = RxDouble(
    PlatformUtils.isDesktop ? Pref.desktopVolume : 1.0,
  );
  final setSystemBrightness = Pref.setSystemBrightness;

  final RxDouble brightness = (-1.0).obs;

  final RxBool showControls = false.obs;

  final RxBool showBrightnessStatus = false.obs;

  final RxBool longPressStatus = false.obs;

  final RxBool controlsLock = false.obs;

  final RxBool isFullScreen = false.obs;
  /// 当前播放来源是不是直播。写入规则：只有明确的直播来源
  /// （[getInstance] 的 `isLive: true`、`setDataSource(isLive: true)`）能置真，
  /// 复位走 [resetToVodSource]。
  bool isLive = false;

  bool _isVertical = false;

  final Rx<VideoFitType> videoFit = Rx(.contain);

  late final RxBool continuePlayInBackground =
      Pref.continuePlayInBackground.obs;

  bool _autoPlay = false;

  // 记录历史记录
  int? _aid;
  String? _bvid;
  int? cid;
  int? _epid;
  int? _seasonId;
  int? _pgcType;
  VideoType _videoType = VideoType.ugc;
  int _heartDuration = 0;
  int? width;
  int? height;

  late final tryLook = !Accounts.get(AccountType.video).isLogin && Pref.p1080;

  late DataSource dataSource;

  Timer? _timer;

  Box setting = GStorage.setting;

  // final Durations durations;

  String get bvid => _bvid!;

  /// 视频播放速度
  double get playbackSpeed => _playbackSpeed.value;

  // 长按倍速
  double get longPressSpeed => _longPressSpeed.value;

  /// [videoPlayerController] instance of Player
  Player? get videoPlayerController => _videoPlayerController;

  /// [videoController] instance of Player
  VideoController? get videoController => _videoController;

  bool isMuted = false;

  /// 听视频
  late final RxBool onlyPlayAudio = false.obs;

  /// 镜像
  late final RxBool flipX = false.obs;

  late final RxBool flipY = false.obs;

  final RxBool isBuffering = true.obs;

  /// 全屏方向
  // ignore: unnecessary_getters_setters
  bool get isVertical => _isVertical;

  set isVertical(bool value) {
    _isVertical = value;
  }

  /// 弹幕开关
  late final RxBool enableShowDanmaku = Pref.enableShowDanmaku.obs;
  late final RxBool enableShowLiveDanmaku = Pref.enableShowLiveDanmaku.obs;
  RxBool get enableShowDanmakuAdaptive =>
      isLive ? enableShowLiveDanmaku : enableShowDanmaku;

  late final bool autoPiP = Pref.autoPiP;
  bool get isPipMode =>
      (Platform.isAndroid && AndroidHelper.isPipMode) ||
      (PlatformUtils.isDesktop && isDesktopPip);
  late bool isDesktopPip = false;
  late nativeapi.Rectangle _lastWindowBounds;
  static nativeapi.Rectangle? _lastPipBounds;

  nativeapi.Rectangle _adjustPipBounds(
    nativeapi.Rectangle lastRect,
    nativeapi.Size size,
    double aspectRatio,
  ) {
    final lastSize = lastRect.size;
    final lastOrientation = lastSize.orientation;
    final orientation = size.orientation;

    if (lastOrientation != orientation) {
      final double width, height;
      switch (orientation) {
        case .portrait:
          if (lastSize.width > size.height) {
            height = min(lastSize.width, _lastWindowBounds.size.height);
            width = height * aspectRatio;
          } else {
            height = size.height;
            width = size.width;
          }
        case .landscape:
          if (lastSize.height > size.width) {
            width = lastSize.height;
            height = width / aspectRatio;
          } else {
            height = size.height;
            width = size.width;
          }
      }

      return _lastPipBounds = nativeapi.Rectangle(
        x: lastRect.x,
        y: lastRect.y,
        width: width,
        height: height,
      );
    }
    return _lastPipBounds = nativeapi.Rectangle(
      x: lastRect.x,
      y: lastRect.y,
      width: lastSize.width,
      height: lastSize.width / aspectRatio,
    );
  }

  bool updatePipBounds(Window window) {
    if (isDesktopPip) {
      _lastPipBounds = window.bounds;
      return true;
    }
    return false;
  }

  late final showWindowTitleBar = Pref.showWindowTitleBar;
  late final RxBool isAlwaysOnTop = false.obs;
  void setAlwaysOnTop(bool value, {Window? window}) {
    window ??= WindowController.instance.window;
    if (window == null) return;

    isAlwaysOnTop.value = value;
    window.isAlwaysOnTop = value;
  }

  void exitDesktopPip() {
    final window = WindowController.instance.window;
    if (window == null) return;

    isDesktopPip = false;
    if (showWindowTitleBar) window.titleBarStyle = .normal;
    window
      ..minimumSize = DeviceUtils.desktopMinSize
      ..bounds = _lastWindowBounds
      ..aspectRatio = 0;
    setAlwaysOnTop(false, window: window);
  }

  void enterDesktopPip() {
    final window = WindowController.instance.window;
    if (window == null) return;

    if (isFullScreen.value) return;

    isDesktopPip = true;

    _lastWindowBounds = window.bounds;

    if (showWindowTitleBar) window.titleBarStyle = .hidden;

    const shortSide = 280.0;
    const minShortSide = 160.0;
    final nativeapi.Size size;
    final nativeapi.Size minimumSize;
    final state = videoPlayerController!.state;
    int width = state.width;
    int height = state.height;
    if (width == 0) width = this.width ?? 16;
    if (height == 0) height = this.height ?? 9;
    final aspectRatio = width / height;
    if (height > width) {
      size = nativeapi.Size(width: shortSide, height: shortSide / aspectRatio);
      minimumSize = nativeapi.Size(
        width: minShortSide,
        height: minShortSide / aspectRatio,
      );
    } else {
      size = nativeapi.Size(width: shortSide * aspectRatio, height: shortSide);
      minimumSize = nativeapi.Size(
        width: minShortSide * aspectRatio,
        height: minShortSide,
      );
    }

    window.minimumSize = minimumSize;
    setAlwaysOnTop(true, window: window);
    if (_lastPipBounds != null) {
      window.bounds = _adjustPipBounds(_lastPipBounds!, size, aspectRatio);
    } else {
      window.contentSize = size;
    }
    window.aspectRatio = aspectRatio;
  }

  void toggleDesktopPip() {
    if (isDesktopPip) {
      exitDesktopPip();
    } else {
      enterDesktopPip();
    }
  }

  late bool _isAutoEnterPip = false;
  bool get isAutoEnterPip => _isAutoEnterPip;

  static bool get _isCurrVideoPage {
    final routing = Get.routing;
    if (routing.route is! GetPageRoute) {
      return false;
    }
    return _isVideoPage(routing.current);
  }

  static bool _isVideoPage(String routeName) {
    return routeName == '/videoV' || routeName == '/liveRoom';
  }

  void enterPip({bool autoEnter = false}) {
    if (videoPlayerController case NativePlayer(:final state)) {
      if (Platform.isIOS) {
        if (videoController?.id.value case final textureId?) {
          IOSPipHelper.enter(
            textureId,
            width: state.width == 0 ? width : state.width,
            height: state.height == 0 ? height : state.height,
            autoEnter: autoEnter,
            state: _iosPipState(state),
          );
        }
        return;
      }
      PageUtils.enterPip(
        autoEnter: autoEnter,
        width: state.width == 0 ? width : state.width,
        height: state.height == 0 ? height : state.height,
        isLive: isLive,
        isPlaying: playerStatus.isPlaying,
      );
    }
  }

  void _disableAutoEnterPip() {
    if (_isAutoEnterPip) {
      if (Platform.isIOS) {
        IOSPipHelper.disableAutoEnter();
      } else {
        PiliAndroidHelper.disableAutoEnterPip();
      }
    }
  }

  Map<String, Object> _iosPipState(PlayerState state, [Duration? position]) {
    return {
      'isPlaying': playerStatus.isPlaying,
      'isBuffering': isBuffering.value,
      'isLive': isLive,
      'position': (position ?? state.position).inMilliseconds,
      'duration': durationInMilliseconds,
      'speed': state.rate,
    };
  }

  void _updateIOSPip([Duration? position]) {
    if (Platform.isIOS && IOSPipHelper.needsUpdate) {
      if (_videoPlayerController case final player?) {
        IOSPipHelper.update(_iosPipState(player.state, position));
      }
    }
  }

  // 弹幕相关配置
  late final enableTapDm = PlatformUtils.isMobile && Pref.enableTapDm;
  late RuleFilter filters = Pref.danmakuFilterRule;
  // 关联弹幕控制器
  DanmakuController<DanmakuExtra>? danmakuController;
  bool showDanmaku = true;
  Set<int> dmState = <int>{};
  late final mergeDanmaku = Pref.mergeDanmaku;
  late final String midHash = getCrc32(
    ascii.encode(Accounts.main.mid.toString()),
    0,
  ).toRadixString(16);
  late final RxDouble danmakuOpacity = Pref.danmakuOpacity.obs;

  late List<double> speedList = Pref.speedList;
  late bool enableAutoLongPressSpeed = Pref.enableAutoLongPressSpeed;
  late final showControlDuration = Pref.enableLongShowControl
      ? const Duration(seconds: 30)
      : const Duration(seconds: 3);
  // 字幕
  late double subtitleFontScale = Pref.subtitleFontScale;
  late double subtitleFontScaleFS = Pref.subtitleFontScaleFS;
  late int subtitlePaddingH = Pref.subtitlePaddingH;
  int? tmpSubtitlePaddingB;
  late int subtitlePaddingB = Pref.subtitlePaddingB;
  late double subtitleBgOpacity = Pref.subtitleBgOpacity;
  final bool showVipDanmaku = Pref.showVipDanmaku; // loop unswitching
  late double subtitleStrokeWidth = Pref.subtitleStrokeWidth;
  late int subtitleFontWeight = Pref.subtitleFontWeight;

  // settings
  late final showFSActionItem = Pref.showFSActionItem;
  late final enableShrinkVideoSize = Pref.enableShrinkVideoSize;
  late final enableSlideVolumeBrightness = Pref.enableSlideVolumeBrightness;
  late final enableSlideFS = Pref.enableSlideFS;
  late final enableScrollVolume = Pref.enableScrollVolume;
  late final enableDragSubtitle = Pref.enableDragSubtitle;
  late final fastForBackwardInSeconds = Pref.fastForBackwardDuration;
  late final fastForBackwardDuration = Duration(
    seconds: fastForBackwardInSeconds,
  );

  late final horizontalSeasonPanel = Pref.horizontalSeasonPanel;
  late final preInitPlayer = Pref.preInitPlayer;
  late final showRelatedVideo = Pref.showRelatedVideo;
  late final showVideoReply = Pref.showVideoReply;
  late final showBangumiReply = Pref.showBangumiReply;
  late final reverseFromFirst = Pref.reverseFromFirst;
  late final horizontalPreview = Pref.horizontalPreview;
  late final showDmChart = Pref.showDmChart;
  late final showViewPoints = Pref.showViewPoints;
  late final showFsScreenshotBtn = Pref.showFsScreenshotBtn;
  late final showFsLockBtn = Pref.showFsLockBtn;
  late final keyboardControl = Pref.keyboardControl;
  late final uiScale = Pref.uiScale;

  late final bool autoEnterFullScreen = Pref.autoEnterFullScreen;
  late final bool autoExitFullscreen = Pref.autoExitFullscreen;
  late final bool autoPlayEnable = Pref.autoPlayEnable;
  late final bool enableVerticalExpand = Pref.enableVerticalExpand;
  late final bool pipNoDanmaku = Pref.pipNoDanmaku;

  late final bool tempPlayerConf = Pref.tempPlayerConf;

  late int? cacheVideoQa = PlatformUtils.isMobile || Platform.isLinux
      ? null
      : Pref.defaultVideoQa;
  late int cacheAudioQa = Pref.defaultAudioQa;
  bool enableHeart = true;
  late final String? hwdec = Pref.enableHA ? Pref.hardwareDecoding : null;

  late final progressType = Pref.btmProgressBehavior;
  late final enableQuickDouble = Pref.enableQuickDouble;
  late final fullScreenGestureReverse = Pref.fullScreenGestureReverse;

  late final isRelative = Pref.useRelativeSlide;
  late final offset = isRelative
      ? Pref.sliderDuration / 100
      : Pref.sliderDuration * 1000;

  num get sliderScale => isRelative ? durationInMilliseconds * offset : offset;

  // 播放顺序相关
  late PlayRepeat playRepeat = Pref.playRepeat;

  TextStyle get subTitleStyle => TextStyle(
    height: 1.5,
    fontSize:
        16 * (isFullScreen.value ? subtitleFontScaleFS : subtitleFontScale),
    letterSpacing: 0.1,
    wordSpacing: 0.1,
    color: Colors.white,
    fontWeight: FontWeight.values[subtitleFontWeight],
    backgroundColor: subtitleBgOpacity == 0
        ? null
        : Colors.black.withValues(alpha: subtitleBgOpacity),
  );

  late final Rx<SubtitleViewConfiguration> subtitleConfig = getSubConfig.obs;

  SubtitleViewConfiguration get getSubConfig {
    final subTitleStyle = this.subTitleStyle;
    return SubtitleViewConfiguration(
      style: subTitleStyle,
      strokeStyle: subtitleBgOpacity == 0
          ? subTitleStyle.copyWith(
              color: null,
              background: null,
              backgroundColor: null,
              foreground: Paint()
                ..color = Colors.black
                ..style = PaintingStyle.stroke
                ..strokeWidth = subtitleStrokeWidth,
            )
          : null,
      padding: EdgeInsets.only(
        left: subtitlePaddingH.toDouble(),
        right: subtitlePaddingH.toDouble(),
        bottom: subtitlePaddingB.toDouble(),
      ),
      textScaleFactor: 1,
    );
  }

  void updateSubtitleStyle() {
    subtitleConfig.value = getSubConfig;
  }

  void onUpdatePadding(EdgeInsets padding) {
    tmpSubtitlePaddingB = null;
    subtitlePaddingB = padding.bottom.round().clamp(0, 200);
    updateSubtitleStyle();
    putSubtitleSettings();
  }

  static PlPlayerController? get instance => _instance;

  static bool instanceExists() {
    return _instance != null;
  }

  static void setPlayCallBack(
    PlayCallback? playCallBack, {
    PlayOwner? playOwner,
  }) {
    _playCallBack = playCallBack;
    _playOwner = playOwner;
  }

  static PlayOwner? _playOwner;
  static PlayOwner? get playOwner => _playOwner;
  static PlayCallback? _playCallBack;

  static Future<void>? playIfExists() {
    return _playCallBack?.call();
  }

  // try to get PlayerStatus
  static PlayerStatus? getPlayerStatusIfExists() {
    return _instance?.playerStatus;
  }

  static Future<void>? pauseIfExists({
    bool notify = true,
    bool isInterrupt = false,
    PauseSource source = PauseSource.system,
  }) {
    // 只在「没有实例」时返回 null；有实例就下发暂停（见
    // `shouldHaltExistingPlayer`：缓冲期 playerStatus 已是 .paused，按 isPlaying
    // 早退会把拔耳机/通知暂停整条丢掉）。
    final instance = _instance;
    if (!shouldHaltExistingPlayer(hasPlayer: instance != null)) {
      return null;
    }
    return instance?.pause(
      notify: notify,
      isInterrupt: isInterrupt,
      source: source,
    );
  }

  static Future<void>? seekToIfExists(Duration position) {
    return _instance?.seekTo(position);
  }

  static double? getVolumeIfExists() {
    return _instance?.volume.value;
  }

  static Future<void>? setVolumeIfExists(
    double volumeNew, {
    bool showIndicator = true,
  }) {
    return _instance?.setVolume(volumeNew, showIndicator: showIndicator);
  }

  Box video = GStorage.video;

  bool visible = true;

  /// 窗口算「在前台」吗？
  ///
  /// 移动端：`visible` 由页面在 `didChangeAppLifecycleState` 里维护，后台是
  /// `.paused`，可靠。
  /// 桌面端：`AppLifecycleState.inactive` 只表示窗口失焦（视频照旧在放，也没有
  /// 「后台不播」的概念），不能当成「人不在场」，否则桌面失焦 30s 后不再自愈。
  bool get _windowInForeground => visible || !PlatformUtils.isMobile;

  /// 现在允许自动恢复吗（人在看/听）？见 [RecoveryPresence]。
  ///
  /// 看门狗据此跳过计数（`WatchdogTickKind.absent`），两条恢复路径据此拒绝
  /// 在背后起播、恢复动作的重开也不自动播放。
  bool get canAutoRecover => RecoveryPresence.canAutoRecover(
    isCurrVideoPage: _isCurrVideoPage,
    visible: _windowInForeground,
    inPipWindow: isPipMode || (Platform.isIOS && IOSPipHelper.isActive),
    keepPlayInBackground: continuePlayInBackground.value,
  );

  DeviceOrientation? _orientation;
  late final checkIsAutoRotate = Platform.isAndroid && mode != .gravity;
  StreamSubscription<OrientationParams>? _orientationListener;

  void _stopOrientationListener() {
    _orientationListener?.cancel();
    _orientationListener = null;
  }

  void _onOrientationChanged(OrientationParams param) {
    _orientation = param.orientation;
    if (Platform.isIOS && !visible) return;
    if (controlsLock.value) return;
    final orientation = param.orientation;
    final isFullScreen = this.isFullScreen.value;
    if (checkIsAutoRotate &&
        param.isAutoRotate != true &&
        (!isFullScreen ||
            _isVertical ||
            orientation == .portraitUp ||
            orientation == .portraitDown)) {
      return;
    }
    switch (orientation) {
      case .portraitUp:
        if (!horizontalScreen && !_isVertical && isFullScreen) {
          if (!isManualFS) {
            triggerFullScreen(status: false, orientation: orientation);
          }
        } else {
          portraitUpMode();
        }
      case .portraitDown:
        if (!horizontalScreen) return;
        portraitDownMode();
      case .landscapeLeft:
        if (!horizontalScreen && !isFullScreen) {
          triggerFullScreen(orientation: orientation, isManualFS: false);
        } else {
          landscapeLeftMode();
        }
      case .landscapeRight:
        if (!horizontalScreen && !isFullScreen) {
          triggerFullScreen(orientation: orientation, isManualFS: false);
        } else {
          landscapeRightMode();
        }
    }
  }

  // 添加一个私有构造函数
  PlPlayerController._() {
    if (PlatformUtils.isMobile && !DeviceUtils.isChromeOS) {
      _orientationListener = NativeDeviceOrientationPlatform.instance
          .onOrientationChanged(
            checkIsAutoRotate: checkIsAutoRotate,
            angleDegrees: Platform.isAndroid ? Pref.angleDegrees : null,
          )
          .listen(_onOrientationChanged);
    }

    if (!Accounts.heartbeat.isLogin || Pref.historyPause) {
      enableHeart = false;
    }

    if (Platform.isAndroid && autoPiP) {
      if (DeviceUtils.sdkInt < 31) {
        final func = Runnable.implement($Runnable(run: _onUserLeaveHint));
        AndroidHelper$ToDart.onUserLeaveHint = func;
        func.release();
      } else {
        _isAutoEnterPip = true;
      }
    } else if (Platform.isIOS && autoPiP && IOSPipHelper.isAvailable) {
      _isAutoEnterPip = true;
    }
  }

  void _onUserLeaveHint() {
    if (playerStatus.isPlaying && _isCurrVideoPage) {
      enterPip();
    }
  }

  // 获取实例 传参
  ///
  /// [isLive] 只用于把实例标记成**直播来源**：本实例是单例，点播页面同样
  /// 调用本方法（默认 `isLive: false`），如果在这里顺手复位，直播标记就会随
  /// 调用顺序漂移（视频页→直播间→返回视频页的窗口期内点播 403 恢复会被
  /// 误判成直播）。复位只有一个出口：[resetToVodSource]。
  static PlPlayerController getInstance({bool isLive = false}) {
    // 如果实例尚未创建，则创建一个新实例
    final instance = _instance ??= PlPlayerController._();
    if (isLive) {
      instance.isLive = true;
    }
    return instance.._playerCount += 1;
  }

  /// 直播间退出：共享实例回到点播语义。
  ///
  /// 单例被视频页与直播间共用，离开直播间后若不复位，返回视频页的点播
  /// 403 恢复会走 [recoveryPathFor] 的直播分支——只重开同一失效地址。
  void resetToVodSource() {
    isLive = false;
  }

  bool _processing = false;
  bool get processing => _processing;

  /// setDataSource 的互斥闸：release 下 assert 失效，两次交错会双 open /
  /// 订阅覆盖。后来的调用排队等前一个结束（不丢弃，避免画面与页面脱节）。
  final _setDataSourceGate = SerialGate();

  /// `Player.create` 时实际下发给 mpv 的 `--http-proxy`（空串 = 直连）。
  /// 代理只在建 Player 时生效，设置变更后靠 [_warnProxyChanged] 提示用户。
  String? _appliedProxy;

  /// 代理变更提示是否已经发过（每次重建 Player 时随 [_appliedProxy] 复位）。
  bool _proxyWarned = false;

  // offline
  bool get isFileSource => dataSource is FileSource;

  // 初始化资源
  Future<void> setDataSource(
    DataSource dataSource, {
    bool isLive = false,
    bool autoplay = true,
    // 初始化播放位置
    Duration? seekTo,
    // 初始化播放速度
    double speed = 1.0,
    int? width,
    int? height,
    Duration? duration,
    // 方向
    bool? isVertical,
    // 记录历史记录
    int? aid,
    String? bvid,
    int? cid,
    int? epid,
    int? seasonId,
    int? pgcType,
    VideoType? videoType,
    VoidCallback? onInit,
    Volume? volume,
    bool autoFullScreenFlag = false,
    int? rotate,
  }) async {
    final ticket = await _setDataSourceGate.acquire();
    try {
      _warnProxyChanged();
      await _openDataSource(
        dataSource,
        isLive: isLive,
        autoplay: autoplay,
        seekTo: seekTo,
        speed: speed,
        width: width,
        height: height,
        duration: duration,
        isVertical: isVertical,
        aid: aid,
        bvid: bvid,
        cid: cid,
        epid: epid,
        seasonId: seasonId,
        pgcType: pgcType,
        videoType: videoType,
        onInit: onInit,
        volume: volume,
        autoFullScreenFlag: autoFullScreenFlag,
        rotate: rotate,
      );
    } finally {
      ticket.release();
    }
  }

  Future<void> _openDataSource(
    DataSource dataSource, {
    required bool isLive,
    required bool autoplay,
    required Duration? seekTo,
    required double speed,
    required int? width,
    required int? height,
    required Duration? duration,
    required bool? isVertical,
    required int? aid,
    required String? bvid,
    required int? cid,
    required int? epid,
    required int? seasonId,
    required int? pgcType,
    required VideoType? videoType,
    required VoidCallback? onInit,
    required Volume? volume,
    required bool autoFullScreenFlag,
    required int? rotate,
  }) async {
    try {
      _processing = true;
      this.isLive = isLive;
      _videoType = videoType ?? VideoType.ugc;
      this.width = width;
      this.height = height;
      this.dataSource = dataSource;
      // 自动播放 = 用户希望它在放（包括 refetch/轮换后的重开）。
      // 否则「用户暂停过 → 重开后真在放」时看门狗会一直跳过计数。
      // 但恢复动作（refetch / 轮换候选地址）在「人不在场」时不许自动起播：
      // 后台/二级页/来电中重开会直接 `play()`，绕过 [_resumeAfterRecovery] 的
      // 可见性守卫（声音在口袋里响）。
      final autoplayNow = autoplay && (!_refetching || canAutoRecover);
      _autoPlay = autoplayNow;
      if (autoplayNow) _pauseIntent.onPlay();
      // 备用地址随 DataSource 一起换；新媒体才清零轮换计数（refetch /
      // 轮换后重开是同一会话的恢复动作）。
      _candidates = dataSource is NetworkSource
          ? dataSource.backups
          : const <String>[];
      if (!_refetching) {
        _candidateRotations = 0;
      }
      // 初始化数据加载状态
      dataStatus.value = DataStatus.loading;
      _stopWatchdog();
      // 只有非 refetch（用户打开/切 P/换画质）才重置恢复预算；
      // refetch 是同一媒体会话的恢复动作，不得清零重试额度。
      if (!_refetching) {
        _recovery.resetForNewMedia();
        _errorGate.resetForNewMedia();
        // 换片/换清晰度：上一个媒体排的退避重试必须作废，否则醒来会对
        // 新数据源再打一发 refetch/open（双开/重开错源）。
        _retryTimer?.cancel();
        _retryTimer = null;
      }
      // 每次真正 open 新数据源都换代：退避定时器按代际丢弃（见
      // [shouldRetryNow]），无论它是非 refetch 还是恢复动作排的。
      _mediaGeneration += 1;
      lastPlayerError.value = null;
      // 初始化全屏方向
      _isVertical = isVertical ?? false;
      _aid = aid;
      _bvid = bvid;
      this.cid = cid;
      _epid = epid;
      _seasonId = seasonId;
      _pgcType = pgcType;

      if (showSeekPreview) {
        _clearPreview();
      }
      cancelLongPressTimer();
      if (_videoPlayerController != null &&
          _videoPlayerController!.state.playing) {
        await pause(notify: false);
      }

      if (_playerCount == 0) {
        return;
      }
      // 配置Player 音轨、字幕等等
      await _createVideoController(dataSource, seekTo, volume, rotate);

      if (_playerCount == 0) {
        _removeListeners();
        _videoPlayerController?.dispose();
        _videoPlayerController = null;
        _videoController = null;
        return;
      }

      updateDuration(duration ?? _videoPlayerController!.state.duration);
      position.value = buffered.value = seekTo?.inSeconds ?? 0;
      _resetLoadStats();

      dataStatus.value = .loaded;
      _startWatchdog();

      if (autoFullScreenFlag && autoEnterFullScreen) {
        triggerFullScreen(status: true);
      }

      await _initializePlayer();
      onInit?.call();
    } catch (err, stackTrace) {
      dataStatus.value = DataStatus.error;
      if (kDebugMode) {
        debugPrint(stackTrace.toString());
        debugPrint('plPlayer err:  $err');
      }
    } finally {
      _processing = false;
    }
  }

  String? shadersDirPath;
  Future<String> get copyShadersToExternalDirectory async {
    if (shadersDirPath != null) {
      return shadersDirPath!;
    }

    return shadersDirPath = await AssetUtils.getOrCopy(
      'assets/shaders',
      Assets.mpvAnime4KShaders.followedBy(Assets.mpvAnime4KShadersLite),
      path.join(appSupportDirPath, 'anime_shaders'),
    );
  }

  late final isAnim = _pgcType == 1 || _pgcType == 4;
  late final Rx<SuperResolutionType> superResolutionType =
      (isAnim ? Pref.superResolutionType : SuperResolutionType.disable).obs;
  Future<void> setShader([SuperResolutionType? type, NativePlayer? pp]) async {
    if (type == null) {
      type = superResolutionType.value;
    } else {
      superResolutionType.value = type;
      if (isAnim && !tempPlayerConf) {
        setting.put(SettingBoxKey.superResolutionType, type.index);
      }
    }
    pp ??= _videoPlayerController!;
    switch (type) {
      case SuperResolutionType.disable:
        return pp.command(const ['change-list', 'glsl-shaders', 'clr', '']);
      case SuperResolutionType.efficiency:
        return pp.command([
          'change-list',
          'glsl-shaders',
          'set',
          PathUtils.buildShadersAbsolutePath(
            await copyShadersToExternalDirectory,
            Assets.mpvAnime4KShadersLite,
          ),
        ]);
      case SuperResolutionType.quality:
        return pp.command([
          'change-list',
          'glsl-shaders',
          'set',
          PathUtils.buildShadersAbsolutePath(
            await copyShadersToExternalDirectory,
            Assets.mpvAnime4KShaders,
          ),
        ]);
    }
  }

  Future<Player> _initPlayer() async {
    assert(_videoPlayerController == null);
    final proxyOptions = VideoUtils.mpvProxyOptions();
    final opt = {
      'video-sync': Pref.videoSync,
      if (Platform.isAndroid) 'ao': Pref.audioOutput,
      ...proxyOptions,
    };
    _appliedProxy = proxyOptions['http-proxy'] ?? '';
    // 新 Player 才重新比对一次：旧的一次性提示标记随之复位。
    _proxyWarned = false;
    final autosync = Pref.autosync;
    if (autosync != '0') {
      opt['autosync'] = autosync;
    }

    final player = await Player.create(
      configuration: PlayerConfiguration(
        logLevel: kDebugMode ? .warn : .error,
        options: opt,
      ),
    );

    // >100% 的音量走 af 增益+限幅，避免直接放大 mpv volume 导致削波
    await setVolumeCapped(
      player,
      PlatformUtils.isMobile ? Pref.playerVolume / 100 : volume.value,
    );

    assert(_videoController == null);

    _videoController = await VideoController.create(
      player,
      configuration: VideoControllerConfiguration(
        enableHardwareAcceleration: hwdec != null,
        androidAttachSurfaceAfterVideoParameters: false,
        hwdec: hwdec,
      ),
    );

    if (Platform.isAndroid) {
      // Avoid sizing the surface using mpv's idle window between media loads.
      player.setProperty('force-window', 'no');
    }

    player.setMediaHeader(userAgent: BrowserUa.pc, referer: HttpString.baseUrl);

    _startListeners(player);

    return player;
  }

  late final buffer = Pref.initBuffer(_playbackSpeed.value);
  late final liveBuffer = Pref.initLiveBuffer();

  // 配置播放器
  Future<void> _createVideoController(
    DataSource dataSource,
    Duration? seekTo,
    Volume? volume,
    int? rotate,
  ) async {
    isBuffering.value = false;
    _heartDuration = 0;
    danmakuController?.clear();

    var player = _videoPlayerController;

    if (player == null) {
      player = await _initPlayer();
      if (_playerCount == 0) {
        _removeListeners();
        player.dispose();
        player = null;
        _videoController = null;
        return;
      }
      _videoPlayerController = player;
      if (isAnim && superResolutionType.value != .disable) {
        await setShader();
      }
    }

    final Map<String, String> extras = {
      if (dataSource is FileSource)
        'cache': 'no'
      else if (isLive)
        ...liveBuffer
      else
        ...buffer,
      'video-rotate': ?rotate?.toString(),
    };

    String video = dataSource.videoSource;
    if (dataSource.audioSource case final audio? when (audio.isNotEmpty)) {
      if (onlyPlayAudio.value) {
        video = audio;
      } else {
        // dely_open need provide length
        video =
            ('edl://'
            '!no_chapters;'
            // '!delay_open,media_type=video;'
            '%${isFileSource ? utf8.encode(video).length : video.length}%$video;'
            '!new_stream;!no_chapters;'
            // '!delay_open,media_type=audio;'
            '%${isFileSource ? utf8.encode(audio).length : audio.length}%$audio');
      }
      audioFilterExtras(volume, map: extras);
    }

    assert(!isLive || seekTo == null);
    await player.open(
      Media(
        video,
        start: seekTo,
        extras: extras.isEmpty ? null : extras,
      ),
      play: false,
    );
  }

  /// 重开当前 media（同一个播放地址），保持旧语义。
  Future<void>? refreshPlayer() {
    if (dataSource is FileSource) {
      return null;
    }
    if (_videoPlayerController case final ctr? when (ctr.current.isNotEmpty)) {
      var media = ctr.current.last;
      if (!isLive) media = media.copyWith(start: ctr.state.position);
      // 重开也是新的一次 open：推进代际，旧的退避重试不得再对这次会话补一发。
      _mediaGeneration += 1;
      return ctr.open(media, play: true);
    }
    return null;
  }

  bool _refetching = false;

  /// 媒体代际号：每次 `open`（新数据源或重开当前 media）都 +1。
  /// 退避定时器记下调度时的代际，醒来时按 [shouldRetryNow] 丢弃过期动作。
  int _mediaGeneration = 0;

  /// 当前媒体的备用地址列表（playurl `backup_url`）与已轮换次数。
  List<String> _candidates = const <String>[];
  int _candidateRotations = 0;

  /// 每个媒体会话最多轮换一次备用地址：轮换是「重取也救不回来」的
  /// 最后一道手段，放开了会在候选间反复摇头。
  static const int maxCandidateRotations = 1;

  /// 重新获取播放地址后重开：[refetchDataSource] 由页面注入；
  /// 未注入时退化为 [refreshPlayer]（重开同一地址）。
  ///
  /// [manual] 为用户在错误占位页点「重试」：视为新的恢复会话，
  /// 重置预算（含 [RecoveryBudget.gaveUp]）；自动恢复不动预算。
  Future<void> refetchAndPlay({bool manual = false}) async {
    final refetch = refetchDataSource;
    // 真机排障入口（保留）：必须在**任何分支之前**打 —— 下次真机上要能区分
    // 「点了但没进函数」（无此行）与「进了但走了哪条路径/是不是被早退挡住」
    // （`dataSource is FileSource` / `_refetching` 两个早退也要能看见）。
    if (kDebugMode) {
      debugPrint(
        '[watchdog] refetch start manual=$manual '
        'path=${recoveryPathFor(isLive: isLive, hasRefetchDataSource: refetch != null).name} '
        'isFileSource=${dataSource is FileSource} refetching=$_refetching '
        'dataStatus=${dataStatus.value.name} errorActive=${dataStatus.error} '
        'playing=${playerStatus.isPlaying} position=${position.value}',
      );
    }
    if (dataSource is FileSource || _refetching) return;
    if (manual) {
      _recovery.resetForNewMedia();
      _errorGate.resetForNewMedia();
    }
    // 直播只有在**没有注入自己的重取回调**时才走重开当前地址：
    // `refetchDataSource` 是进程单例上的字段，视频页注入后直播也看得见，
    // 所以直播页会在进入时用自己的回调覆盖、离开时按 identical 复原，
    // 避免拿起别的页面的 playurl（REVIEW-PN P1-1）。
    // 并发闸门必须在**两条恢复分支之前**：`reopenCurrent`（直播/无重取回调）
    // 之前直接 `refreshPlayer() → await → _resumeAfterRecovery()`，不置
    // `_refetching`，占位页连点「重试」能并发打两次 `open`。
    _refetching = true;
    try {
      if (recoveryPathFor(
            isLive: isLive,
            hasRefetchDataSource: refetch != null,
          ) ==
          RecoveryPath.reopenCurrent) {
        // 没有播放器/没有当前 media 时重开是空操作，不算恢复成功。
        final reopen = refreshPlayer();
        if (reopen == null) {
          // 排障入口（保留）：进函数了但重开落空，不能算「没点重试」。
          if (kDebugMode) {
            debugPrint(
              '[watchdog] refetch abort: reopenCurrent 无可重开 media '
              'position=${position.value}',
            );
          }
          return;
        }
        await reopen;
        await _resumeAfterRecovery();
        // 两条恢复路径成功后都要撤掉错误占位：真机上「重试」走的是这条
        // 分支（直播），不清的话播放恢复了但错误浮层还在。
        _clearRecoveryError();
        return;
      }
      final seekTo = isLive ? null : _videoPlayerController?.state.position;
      final source = await refetch!();
      if (_instance == null) return;
      await _applyDataSource(source, seekTo: seekTo);
      await _resumeAfterRecovery();
      // _applyDataSource 内部吞掉异常并置 error，失败时不能清占位。
      if (!dataStatus.error) _clearRecoveryError();
    } catch (err) {
      if (kDebugMode) debugPrint('refetchAndPlay failed: $err');
      // 重取也拿不到新地址：退化到 playurl 给的 backup_url 候选，
      // 而不是直接把用户丢进错误占位。
      if (!await _rotateCandidate()) {
        lastPlayerError.value = '重新获取播放地址失败';
      }
    } finally {
      _refetching = false;
    }
  }

  /// 恢复成功后撤掉错误占位（[ErrorPlaceholderState]）：清 `lastPlayerError`，
  /// 仅当当前是 `DataStatus.error` 时收回 `loaded`。
  ///
  /// 两条恢复路径（refetch 成功 / 重开当前地址成功）统一走这里，避免
  /// 「播放已恢复但『播放卡住，自动恢复已停止』还浮在画面上」（vivo 实测）。
  void _clearRecoveryError() {
    final state = ErrorPlaceholderState.clearedAfterRecovery(
      dataStatus: dataStatus.value,
      lastPlayerError: lastPlayerError.value,
    );
    lastPlayerError.value = state.lastPlayerError;
    dataStatus.value = state.dataStatus;
  }

  /// 重取/重开之后确认播放器真的回到播放态。
  ///
  /// Android 上 mpv 停在 paused-for-cache 时，`open(play: true)` 之后
  /// `state.playing` 可能仍是 false，还会令 `_autoPlay → playIfExists()`
  /// 的页面回调也落空；这种「重开成功了但没在放」就是真机上
  /// 「重新联网后也不自动恢复」的第二个原因，所以这里补一次显式 `play()`。
  Future<void> _resumeAfterRecovery() async {
    final ctr = _videoPlayerController;
    if (ctr == null || userPaused) return;
    // 人不在场（切后台 / 压栈二级页 / 来电打断）不得在背后恢复播放：
    // 这些暂停是 [PauseSource.system]，不会置 `userPaused`，只能靠这里兜住。
    if (!canAutoRecover) {
      if (kDebugMode) {
        debugPrint(
          '[watchdog] recovery resume skipped: 人不在场 '
          'visible=$visible isCurrVideoPage=$_isCurrVideoPage '
          'pip=$isPipMode background=${continuePlayInBackground.value}',
        );
      }
      return;
    }
    if (ctr.state.playing) return;
    if (kDebugMode) {
      debugPrint(
        '[watchdog] recovery resume: playing=false → play() '
        'position=${position.value} buffering=${isBuffering.value}',
      );
    }
    await play(hideControls: false);
  }

  /// 在 [NetworkSource.backups] 里换一个地址重开（每个媒体最多一次）。
  ///
  /// 返回 true 表示已切到新地址并重开。
  Future<bool> _rotateCandidate() async {
    final source = dataSource;
    if (source is! NetworkSource || _rotateInProgress) {
      return false;
    }
    if (_candidateRotations >= maxCandidateRotations) return false;
    final next = PlayCandidates.nextCandidate(source.videoSource, _candidates);
    if (next == null) return false;

    _candidateRotations += 1;
    final rotated = PlayCandidates.buildRotatedSource(source: source, next: next);
    if (kDebugMode) {
      debugPrint('rotate candidate -> ${Uri.tryParse(next)?.host}');
    }
    final seekTo = isLive ? null : _videoPlayerController?.state.position;
    // 视为恢复动作：不清预算、不清轮换计数。
    final wasRefetching = _refetching;
    _refetching = true;
    _rotateInProgress = true;
    try {
      lastPlayerError.value = null;
      await _applyDataSource(rotated, seekTo: seekTo);
      return true;
    } catch (err) {
      if (kDebugMode) debugPrint('rotate candidate failed: $err');
      return false;
    } finally {
      _rotateInProgress = false;
      _refetching = wasRefetching;
    }
  }

  bool _rotateInProgress = false;

  /// mpv 的 `--http-proxy` 只在 `Player.create` 时生效。设置页改了 host/port
  /// 之后不重建 Player 会静默沿用旧代理（表现为「改了设置还是连不上/绕不过去」），
  /// 这里在每次起播时比对一次并提示「需重新进入播放页」。
  /// 设置页回调不在本 lane（`lib/pages/setting/`），见 LANE-P.md 待办。
  /// 提示只发一次（[_proxyWarned]）：切集/换画质会反复走 `setDataSource`，
  /// 每次都弹会把「起播」变成弹窗轰炸。
  void _warnProxyChanged() {
    if (_proxyWarned) return;
    final applied = _appliedProxy;
    if (applied == null) return;
    final current = VideoUtils.mpvProxyOptions()['http-proxy'] ?? '';
    if (current == applied) return;
    _proxyWarned = true;
    SmartDialog.showToast(
      '代理设置已修改，重新进入播放页后生效',
      displayTime: const Duration(seconds: 3),
    );
  }

  /// 用新的 [DataSource] 走完整 [setDataSource] 流程，保留当前播放位置与元数据。
  Future<void> _applyDataSource(DataSource source, {Duration? seekTo}) {
    return setDataSource(
      source,
      isLive: isLive,
      autoplay: true,
      seekTo: seekTo,
      width: width,
      height: height,
      duration: durationInMilliseconds > 0
          ? Duration(milliseconds: durationInMilliseconds)
          : null,
      isVertical: _isVertical,
      aid: _aid,
      bvid: _bvid,
      cid: cid,
      epid: _epid,
      seasonId: _seasonId,
      pgcType: _pgcType,
      videoType: _videoType,
    );
  }

  // 开始播放
  Future<void> _initializePlayer() async {
    if (_instance == null) return;
    // 设置倍速
    if (_videoPlayerController != null) {
      final speed = isLive ? 1.0 : playbackSpeed;
      if (_videoPlayerController!.state.rate != speed) {
        await setPlaybackSpeed(speed);
      }
    }
    _initVideoFit();

    // 自动播放
    if (_autoPlay) {
      playIfExists();
    }
  }

  List<StreamSubscription>? _subscriptions;
  final Set<ValueChanged<Duration>> _positionListeners = {};
  final Set<ValueChanged<PlayerStatus>> _statusListeners = {};

  Timer? _wakeLockTimer;

  void _startWakeLockTimer() {
    _wakeLockTimer?.cancel();
    _wakeLockTimer = Timer(
      const Duration(milliseconds: 500),
      _stopWakeLock,
    );
  }

  void _stopWakeLockTimer() {
    _wakeLockTimer?.cancel();
    _wakeLockTimer = null;
  }

  void _stopWakeLock() {
    WakelockPlus.disable();
    _updatePlaybackState(debugLabel: 'onVideoPaused');
  }

  void _updatePlaybackState({Duration? position, String? debugLabel}) {
    videoPlayerServiceHandler?.onUpdateState(
      playerStatus,
      isBuffering.value,
      isLive,
      position: position ?? _videoPlayerController!.state.position,
      speed: playbackSpeed,
      debugLabel: debugLabel,
    );
    _updateIOSPip(position);
  }

  /// 播放事件监听
  void _startListeners(NativePlayer player) {
    assert(_subscriptions == null);
    final stream = player.stream;
    _subscriptions = [
      /// playing
      stream.playing.listen((bool playing) {
        if (playing) {
          playerStatus = .playing;
          _stopWakeLockTimer();
          _updatePlaybackState();
          WakelockPlus.enable();

          if (_isAutoEnterPip) {
            if (_isCurrVideoPage) {
              enterPip(autoEnter: true);
            } else {
              _disableAutoEnterPip();
            }
          }
        } else {
          playerStatus = .paused;
          _startWakeLockTimer();
          _disableAutoEnterPip();
          _updateIOSPip();
        }

        for (final element in _statusListeners) {
          element(playing ? .playing : .paused);
        }

        final seconds = videoPlayerController!.state.position.inSeconds;
        if (seconds != 0) {
          makeHeartBeat(seconds, type: .status);
        }
      }),

      ///completed
      stream.completed.listen((bool completed) {
        if (completed) {
          playerStatus = .completed;
          _startWakeLockTimer();

          for (final element in _statusListeners) {
            element(.completed);
          }

          makeHeartBeat(-1, type: .completed);
        }
      }),

      /// position
      stream.position.listen((Duration position) {
        final posInSeconds = position.inSeconds;

        if (posInSeconds != this.position.value) {
          if (posInSeconds == 0 && playerStatus.isPlaying) {
            _updatePlaybackState(position: position);
          }

          this.position.value = posInSeconds;

          makeHeartBeat(posInSeconds);
        }

        for (final element in _positionListeners) {
          element(position);
        }
      }),
      stream.duration.listen((Duration duration) {
        updateDuration(duration);
        _updateIOSPip();
      }),
      stream.buffer.listen((Duration buffer) {
        buffered.value = buffer.inSeconds;
      }),
      stream.buffering.listen((bool buffering) {
        isBuffering.value = buffering;
        if (buffering) {
          _startLoadStatsTimer();
        } else {
          _stopLoadStatsTimer();
        }
        if (!playerStatus.isCompleted) {
          _stopWakeLockTimer();
          _updatePlaybackState();
        }
      }),
      if (kDebugMode)
        stream.log.listen(((PlayerLog log) {
          if (log.level == 'error' || log.level == 'fatal') {
            // 真机：一次断网会反复 open，同一条 ffmpeg 错误会在 debug 下每轮弹一次。
            final key = 'log:${log.prefix}:${log.text}';
            if (_errorGate.shouldReport(key)) {
              Utils.reportError(
                '${log.level}: ${log.prefix}: ${log.text}\n${player.state.playlist}',
                null,
              );
            }
          } else {
            debugPrint(log.toString());
          }
        })),
      stream.error.listen((String event) {
        if (dataSource is FileSource &&
            event.startsWith("Failed to open file")) {
          return;
        }
        // 直播与点播共用同一套分类 + 预算 + 可取消重试：
        // 之前直播只认 3 个前缀（3s 后无上限 refreshPlayer、Timer 不可取消），
        // 其余（含 403）直接 return ⇒ 永久「加载中」。
        _handlePlayerError(event, player);
      }),
    ];
  }

  Timer? _retryTimer;
  Timer? _watchdogTimer;
  final _watchdog = WatchdogTracker();
  final _recovery = RecoveryBudget();
  final _selfRecovery = SelfRecoveryGate();

  /// 报错通道去重（同一错误 10s 内只报一次；解码器提示每媒体只说一次）。
  final _errorGate = ErrorReportGate();

  /// stream.error 的接线：分类 + 动作全部由 [PlayerErrorPolicy.decideAction]
  /// 决定（直播/点播的差异也在那里，纯函数可离线单测），这里只落地动作。
  ///
  /// 去抖：[_retryTimer] 非空表示已排了重试，同一批错误事件不再叠加。
  /// 上限：[RecoveryBudget] 的 urlInvalid/transient 计数；用尽后只置错误态。
  void _handlePlayerError(String event, Player player) {
    final kind = PlayerErrorPolicy.classifyPlayerError(event);
    final action = PlayerErrorPolicy.decideAction(
      isLive: isLive,
      kind: kind,
      budget: _recovery,
    );
    switch (action.kind) {
      case PlayerErrorActionKind.report:
        if (onlyPlayAudio.value) return;
        if (event.startsWith("error running") ||
            event.startsWith("Failed to open .") ||
            event.startsWith("Cannot open") ||
            event.startsWith("Can not open")) {
          return;
        }
        if (!kDebugMode && _errorGate.shouldReport('event:$event')) {
          Utils.reportError('$event\n${player.state.playlist}');
        }
      case PlayerErrorActionKind.hintCodec:
        lastPlayerError.value = '无法加载解码器，可尝试切换软解';
        // 解码器错误会在每次 open 重试时重发；每次都弹 toast 就会变成“报错队列”。
        if (_errorGate.oncePerMedia('hintCodec')) {
          SmartDialog.showToast('无法加载解码器, $event，可能会切换至软解');
        }
      case PlayerErrorActionKind.refetch:
        if (_retryTimer != null) return;
        _recovery.urlInvalid += 1;
        _scheduleRetry(action.delay!, () {
          final toast = action.toast;
          if (toast != null) SmartDialog.showToast(toast);
          refetchAndPlay();
        });
      case PlayerErrorActionKind.reopen:
        if (_retryTimer != null) return;
        _recovery.transient += 1;
        _scheduleRetry(action.delay!, () {
          // 点播只在「缓冲中且无数据」时重开，不打断已自行恢复的播放；
          // 直播没有 buffered 语义，直接重连。
          if (action.requiresBufferStall &&
              !(isBuffering.value && buffered.value == 0)) {
            return;
          }
          final toast = action.toast;
          if (toast != null) {
            SmartDialog.showToast(
              toast,
              displayTime: const Duration(milliseconds: 500),
            );
          }
          refreshPlayer();
        });
      case PlayerErrorActionKind.exhausted:
        // 重取额度用尽：先试 playurl 的 backup_url 候选（每媒体一次），
        // 候选也没有才落到错误占位（占位里的「重试」= manual refetch）。
        lastPlayerError.value = action.errorText;
        if (action.tryCandidateRotation) _rotateCandidate();
        if (action.setErrorState) dataStatus.value = DataStatus.error;
    }
  }

  void _scheduleRetry(Duration delay, VoidCallback action) {
    _retryTimer?.cancel();
    final scheduledGeneration = _mediaGeneration;
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      if (_instance == null || _videoPlayerController == null) return;
      // 排了重试之后媒体可能已经换掉（换片/换清晰度/重开）：代际不符就
      // 丢弃这次动作，不许把 refetch/open 打到新会话上。
      if (!shouldRetryNow(scheduledGeneration, _mediaGeneration)) return;
      action();
    });
  }

  /// 加载观测：只在缓冲中采样（mpv cache-speed 为 1s 窗口，开销是一次属性查询）
  void _startLoadStatsTimer() {
    if (_loadStatsTimer != null) return;
    _loadStatsTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _tickLoadStats(),
    );
  }

  void _stopLoadStatsTimer() {
    _loadStatsTimer?.cancel();
    _loadStatsTimer = null;
    loadSpeedBps.value = 0;
    // 缓冲结束（或已不再采样）时 ETA 失去意义，留着只会让浮层显示过期的
    // 「预计还需 X」。stallSeconds 有意不在这里清：buffering 反复抖动时
    // 清了就永远攒不到看门狗的 30s，复位归看门狗（前进/暂停/新媒体）。
    stallEta.value = null;
  }

  void _resetLoadStats() {
    loadSpeedBps.value = 0;
    _clearStall();
  }

  /// 卡住观测值复位（秒数 + ETA）。
  void _clearStall() {
    stallSeconds.value = 0;
    stallEta.value = null;
  }

  /// 读 mpv 整型属性（mpv_get_property_string 对 INT64 会转成字符串）。
  /// 取不到（未初始化 / 属性缺失 / 已销毁）返回 null。
  int? _mpvIntProperty(String name) {
    final player = _videoPlayerController;
    if (player == null) return null;
    try {
      final raw = player.getProperty(name).trim();
      if (raw.isEmpty || raw == '-') return null;
      return int.tryParse(raw);
    } catch (_) {
      return null;
    }
  }

  void _tickLoadStats() {
    if (_videoPlayerController == null) return;

    final speed = _mpvIntProperty('cache-speed');
    if (speed != null) {
      loadSpeedBps.value = speed < 0 ? 0 : speed;
    }

    stallEta.value = LoadStats.estimateResumeWait(
      speedBps: loadSpeedBps.value,
      fileSizeBytes: _mpvIntProperty('file-size') ?? 0,
      durationSecs: duration.value.toDouble(),
      cacheAheadSecs: max(0, buffered.value - position.value).toDouble(),
    );
  }

  /// 看门狗：独立 2s 采样，不依赖 buffering 事件。
  /// 位置前进即复位卡住计数；30s 自动 refetch（≤2 次，间隔≥30s）；
  /// 90s 置错误态。计数条件见 [WatchdogTracker]。
  void _startWatchdog() {
    _watchdogTimer ??= Timer.periodic(
      const Duration(seconds: 2),
      (_) => _tickWatchdog(),
    );
  }

  void _stopWatchdog() {
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
    _watchdog.reset();
    _selfRecovery.reset();
  }

  void _tickWatchdog() {
    if (_videoPlayerController == null) return;

    final tick = _watchdog.tick(
      WatchdogSample(
        position: position.value,
        buffered: buffered.value,
        playing: playerStatus.isPlaying,
        buffering: isBuffering.value,
        userPaused: userPaused,
        userPresent: canAutoRecover,
        completed: playerStatus.isCompleted,
        refetchCount: _recovery.autoRefetch,
      ),
    );

    switch (tick.kind) {
      case WatchdogTickKind.advanced:
        _clearStall();
        // 恢复预算不因单次前进清零：连续健康前进累计满 30s 才衰减。
        _recovery.onProgressTick();
        // 错误态由 [_selfRecovery] 单独撤（见下）；这里只清提示类文案。
        if (!dataStatus.error) {
          lastPlayerError.value = null;
        }
      case WatchdogTickKind.userPaused:
      case WatchdogTickKind.absent:
      case WatchdogTickKind.completed:
        // 用户暂停/人不在场/播放结束：卡住计数与 ETA 都不再有意义。
        _clearStall();
      case WatchdogTickKind.stalled:
        stallSeconds.value = tick.stallSeconds;
        _recovery.onStallTick();
    }

    final action = tick.action;
    if (kDebugMode) {
      // 真机排障入口（保留）：断网后每秒 2 行中找这一行即可看出
      // 卡住计数是否在涨、mpv 是否把缓存暂停报成了 playing=false。
      debugPrint(
        '[watchdog] positionAdvanced=${tick.positionAdvanced} '
        'playing=${playerStatus.isPlaying} buffering=${isBuffering.value} '
        'position=${position.value} buffered=${buffered.value} '
        'stall=${tick.stallSeconds} userPaused=$userPaused '
        'present=$canAutoRecover refetch=${_recovery.autoRefetch} '
        'action=${action.name}',
      );
    }

    // 自发恢复：`giveUp` 之后网络恢复、mpv 自己续上播放时也要撤掉错误占位。
    // 必须每拍都喂（未前进/未播放/暂停/结束要打断连续计数），清占位仍需连续
    // 2 拍前进的滞回，避免单次杂散 position 变化把刚置上的错误态抹掉。
    if (_selfRecovery.onWatchdogTick(
      errorActive: dataStatus.error,
      positionAdvanced: tick.positionAdvanced,
      playing: playerStatus.isPlaying,
      userPaused: userPaused,
      completed: playerStatus.isCompleted,
    )) {
      _clearRecoveryError();
      // 自愈 = 新的恢复会话：解除 giveUp 并归还自动重取额度。
      _recovery.onSelfRecovered();
      if (kDebugMode) {
        debugPrint(
          '[watchdog] selfRecover: 连续${_selfRecovery.requiredHealthyTicks}拍前进 → clear error '
          'position=${position.value} budgetReset(gaveUp=false, refetch=0)',
        );
      }
    }

    switch (action) {
      case WatchdogAction.none:
      case WatchdogAction.hint:
        break;
      case WatchdogAction.autoRefetch:
        _recovery.onRefetchStarted();
        lastPlayerError.value = '正在重新获取播放地址';
        if (kDebugMode) {
          debugPrint(
            '[watchdog] autoRefetch stall=${tick.stallSeconds}s '
            'refetchCount=${_recovery.autoRefetch} '
            'playing=${playerStatus.isPlaying}',
          );
        }
        refetchAndPlay();
      case WatchdogAction.giveUp:
        if (_recovery.gaveUp) return;
        _recovery.giveUpNow();
        lastPlayerError.value = '播放卡住，自动恢复已停止';
        dataStatus.value = DataStatus.error;
        if (kDebugMode) {
          debugPrint(
            '[watchdog] giveUp stall=${tick.stallSeconds}s '
            'refetchCount=${_recovery.autoRefetch} '
            'position=${position.value} buffered=${buffered.value}',
          );
        }
    }
  }

  /// 移除事件监听
  void _removeListeners() {
    _stopLoadStatsTimer();
    _stopWatchdog();
    _retryTimer?.cancel();
    _retryTimer = null;
    _resetLoadStats();
    _subscriptions?.forEach((e) => e.cancel());
    _subscriptions?.clear();
    _subscriptions = null;
  }

  /// 跳转至指定位置
  Future<void> seekTo(Duration position) async {
    if (_playerCount == 0) return;

    _heartDuration = position.inSeconds;

    danmakuController?.clear();
    final ctr = _videoPlayerController;
    // 没有播放器时旧行为是空操作；补状态更新不能把 null 变成崩溃。
    if (ctr == null) return;
    try {
      await ctr.seek(position);
      // seek 成功必须把**新位置**推进通知栏/状态流（`_updatePlaybackState`
      // 内部同时刷新 PiP）：否则 `updatePosition` 停在 seek 前的值 ——
      // 锁屏进度回跳、`fastForward` 以旧位置为基准。
      _updatePlaybackState(position: position);
    } catch (e) {
      if (kDebugMode) debugPrint('seek failed: $e');
    }
  }

  /// 设置倍速
  Future<void> setPlaybackSpeed(double speed) async {
    lastPlaybackSpeed = playbackSpeed;

    if (speed == _videoPlayerController?.state.rate) return;

    await _videoPlayerController?.setRate(speed);
    if (!isLive) _playbackSpeed.value = speed;
    _updatePlaybackState();
    if (danmakuController != null) {
      try {
        danmakuController?.updateOption(
          danmakuController!.option.copyWith(
            duration: DanmakuOptions.danmakuDuration / speed,
            staticDuration: DanmakuOptions.danmakuStaticDuration / speed,
          ),
        );
      } catch (_) {}
    }
  }

  /// 播放视频
  Future<void> play({bool repeat = false, bool hideControls = true}) async {
    if (_playerCount == 0) return;
    // 用户意图：播放（看门狗重新开始计数）
    _pauseIntent.onPlay();
    // 播放时自动隐藏控制条
    if (hideControls) controls = false;
    // repeat为true，将从头播放
    if (repeat) {
      await seekTo(Duration.zero);
    }

    await _videoPlayerController?.play();

    audioSessionHandler?.setActive(true);

    playerStatus = .playing;
  }

  /// 暂停播放。
  ///
  /// [source] 决定这次暂停是否代表用户意图：只有用户 UI 入口
  /// （播放/暂停按钮、双击画面、控制条）传 [PauseSource.user]；
  /// 生命周期、音频焦点、耳机拔出、页面切换、截图、内部重开等一律默认
  /// [PauseSource.system]，不得污染 `userPaused`（否则看门狗会跳过计数，
  /// 真机切飞行模式后卡死不再上报/恢复）。
  ///
  /// [notify] / [isInterrupt] 保持原语义：只控制是否让出音频焦点。
  Future<void> pause({
    bool notify = true,
    bool isInterrupt = false,
    PauseSource source = PauseSource.system,
  }) async {
    // 意图先记账再 await 播放器：mpv 已销毁/缓冲期时 `pause()` 可能抛错或拖住，
    // 记为系统暂停会把用户按下的暂停吞掉（缓冲填满后自动续播）。
    _pauseIntent.onPause(source);
    final pausePlayer = debugPausePlayer ?? _videoPlayerController?.pause;
    if (pausePlayer != null) {
      await pausePlayer();
    }
    playerStatus = .paused;

    // 主动暂停时让出音频焦点
    if (!isInterrupt) {
      audioSessionHandler?.setActive(false);
    }
  }

  bool tripling = false;

  /// 隐藏控制条
  void hideTaskControls() {
    _timer?.cancel();
    _timer = Timer(showControlDuration, () {
      if (!isSeeking.value && !tripling && hoverDx == null) {
        controls = false;
      }
      _timer = null;
    });
  }

  void onSeekStart(int seekFrom) {
    seekPosition.value = seekFrom;
    isSeeking.value = true;
  }

  void onSeekEnd() {
    hidePreviewIfNeeded();
    hasToasted = false;
    isSeeking.value = false;
    hideTaskControls();
  }

  final RxBool volumeIndicator = false.obs;
  Timer? volumeTimer;
  bool volumeInterceptEventStream = false;

  final double maxVolume = PlatformUtils.isDesktop ? Pref.maxVolume : 1.0;
  Future<void> setVolume(double volume, {bool showIndicator = true}) async {
    if (this.volume.value != volume) {
      this.volume.value = volume;
      try {
        if (PlatformUtils.isDesktop) {
          await setVolumeCapped(_videoPlayerController, volume);
        } else {
          FlutterVolumeController.updateShowSystemUI(false);
          await FlutterVolumeController.setVolume(volume);
        }
      } catch (err) {
        if (kDebugMode) debugPrint(err.toString());
      }
    }
    if (showIndicator) {
      volumeIndicator.value = true;
    }
    volumeInterceptEventStream = true;
    volumeTimer?.cancel();
    volumeTimer = Timer(const Duration(milliseconds: 200), () {
      volumeIndicator.value = false;
      volumeInterceptEventStream = false;
      if (PlatformUtils.isDesktop) {
        setting.put(SettingBoxKey.desktopVolume, volume.toPrecision(3));
      }
    });
  }

  /// Toggle Change the videofit accordingly
  void toggleVideoFit(VideoFitType value) {
    _prefFit = videoFit.value = value;
    video.put(VideoBoxKey.cacheVideoFit, value.index);
  }

  /// 读取fit
  var _prefFit = VideoFitType.values[Pref.cacheVideoFit];
  void _initVideoFit() {
    if (_prefFit == .fill && _isVertical) {
      videoFit.value = .contain;
    } else {
      videoFit.value = _prefFit;
    }
  }

  /// 设置后台播放
  void setBackgroundPlay(bool val) {
    videoPlayerServiceHandler?.enableBackgroundPlay = val;
    if (!tempPlayerConf) {
      setting.put(SettingBoxKey.enableBackgroundPlay, val);
    }
  }

  set controls(bool visible) {
    showControls.value = visible;
    _timer?.cancel();
    if (visible) {
      hideTaskControls();
    }
  }

  Timer? longPressTimer;
  void cancelLongPressTimer() {
    longPressTimer?.cancel();
    longPressTimer = null;
  }

  /// 设置长按倍速状态 live模式下禁用
  Future<void> setLongPressStatus(bool val) async {
    if (isLive) {
      return;
    }
    if (controlsLock.value) {
      return;
    }
    if (longPressStatus.value == val) {
      return;
    }
    if (val) {
      if (playerStatus.isPlaying) {
        longPressStatus.value = val;
        HapticFeedback.lightImpact();
        await setPlaybackSpeed(
          enableAutoLongPressSpeed ? playbackSpeed * 2 : longPressSpeed,
        );
      }
    } else {
      // if (kDebugMode) debugPrint('$playbackSpeed');
      longPressStatus.value = val;
      await setPlaybackSpeed(lastPlaybackSpeed);
    }
  }

  bool get isCompleted =>
      videoPlayerController!.state.completed ||
      durationInMilliseconds - positionInMilliseconds <= 50;

  // 双击播放、暂停
  Future<void> onDoubleTapCenter() async {
    if (!isLive && isCompleted) {
      await videoPlayerController!.seek(Duration.zero);
      await videoPlayerController!.play();
    } else if (videoPlayerController!.state.playing) {
      await pause(source: PauseSource.user);
    } else {
      await play(hideControls: false);
    }
  }

  final RxBool mountSeekBackwardButton = false.obs;
  final RxBool mountSeekForwardButton = false.obs;

  void onDoubleTapSeekBackward() {
    mountSeekBackwardButton.value = true;
  }

  void onDoubleTapSeekForward() {
    mountSeekForwardButton.value = true;
  }

  void onForward(Duration duration) {
    onForwardBackward(videoPlayerController!.state.position + duration);
  }

  void onBackward(Duration duration) {
    onForwardBackward(videoPlayerController!.state.position - duration);
  }

  void multiBackwardStart([_]) {
    isSeeking.value = true;
    seekPosition.value = max(0, seekPosition.value - fastForBackwardInSeconds);
  }

  void multiBackwardEnd() {
    if (isSeeking.value) {
      isSeeking.value = false;
      onForwardBackward(Duration(seconds: seekPosition.value));
    } else {
      onBackward(fastForBackwardDuration);
    }
  }

  void onForwardBackward(Duration duration) {
    seekTo(
      duration.clamp(Duration.zero, videoPlayerController!.state.duration),
    ).whenComplete(play);
  }

  void doubleTapFuc(DoubleTapType type) {
    if (!enableQuickDouble) {
      onDoubleTapCenter();
      return;
    }
    switch (type) {
      case DoubleTapType.left:
        // 双击左边区域 👈
        onDoubleTapSeekBackward();
        break;
      case DoubleTapType.center:
        onDoubleTapCenter();
        break;
      case DoubleTapType.right:
        // 双击右边区域 👈
        onDoubleTapSeekForward();
        break;
    }
  }

  /// 关闭控制栏
  void onLockControl(bool val) {
    feedBack();
    controlsLock.value = val;
    if (!val && showControls.value) {
      showControls.refresh();
    }
    controls = !val;
  }

  void _setFullScreen(bool val) {
    isFullScreen.value = val;
    updateSubtitleStyle();
  }

  double screenRatio = 0.0;
  bool isManualFS = true;
  late final FullScreenMode mode = Pref.fullScreenMode;
  late final horizontalScreen = Pref.horizontalScreen;
  late final removeSafeArea = Pref.removeSafeArea;

  Future<void>? changeOrientation({
    required bool isVertical,
    DeviceOrientation? orientation,
  }) {
    if (orientation == null && (mode == .none || mode == .gravity)) {
      return null;
    }
    if (orientation == null &&
        (mode == .vertical ||
            (mode == .auto && isVertical) ||
            (mode == .ratio && (isVertical || screenRatio < kScreenRatio)))) {
      return portraitUpMode();
    } else {
      // https://github.com/flutter/flutter/issues/73651
      // https://github.com/flutter/flutter/issues/183708
      if (Platform.isAndroid) {
        if ((orientation ?? _orientation) == .landscapeRight) {
          return landscapeRightMode();
        } else {
          return landscapeLeftMode();
        }
      } else {
        if (orientation == .landscapeLeft) {
          return landscapeLeftMode();
        } else {
          return landscapeRightMode();
        }
      }
    }
  }

  // 全屏
  bool _fsProcessing = false;
  Future<void> triggerFullScreen({
    bool status = true,
    bool inAppFullScreen = false,
    DeviceOrientation? orientation,
    bool isManualFS = true,
  }) async {
    if (isDesktopPip) return;
    if (isFullScreen.value == status) return;

    if (_fsProcessing) return;
    _fsProcessing = true;
    this.isManualFS = isManualFS;
    try {
      if (status) {
        if (PlatformUtils.isMobile) {
          hideSystemBar();
          await changeOrientation(
            isVertical: isVertical,
            orientation: orientation,
          );
        } else {
          enterDesktopFullScreen(inAppFullScreen: inAppFullScreen);
        }
      } else {
        if (PlatformUtils.isMobile) {
          if (!removeSafeArea) {
            showSystemBar();
          }
          if (orientation == null && mode == .none) {
            return;
          }
          await resetScreenRotation();
        } else {
          exitDesktopFullScreen();
        }
      }
    } finally {
      _setFullScreen(status);
      _fsProcessing = false;
    }
  }

  void addPositionListener(ValueChanged<Duration> listener) {
    if (_playerCount == 0) return;
    _positionListeners.add(listener);
  }

  void removePositionListener(ValueChanged<Duration> listener) =>
      _positionListeners.remove(listener);

  void addStatusLister(ValueChanged<PlayerStatus> listener) {
    if (_playerCount == 0) return;
    _statusListeners.add(listener);
  }

  void removeStatusLister(ValueChanged<PlayerStatus> listener) =>
      _statusListeners.remove(listener);

  // 记录播放记录
  Future<void>? makeHeartBeat(
    int progress, {
    HeartBeatType type = .playing,
    bool isManual = false,
    dynamic aid,
    dynamic bvid,
    dynamic cid,
    dynamic epid,
    dynamic seasonId,
    dynamic pgcType,
    VideoType? videoType,
  }) {
    if (isLive ||
        !enableHeart ||
        progress == 0 ||
        (playerStatus.isPaused && !isManual)) {
      return null;
    }

    Future<void> send() {
      return VideoHttp.heartBeat(
        aid: aid ?? _aid,
        bvid: bvid ?? _bvid,
        cid: cid ?? this.cid,
        progress: progress,
        epid: epid ?? _epid,
        seasonId: seasonId ?? _seasonId,
        subType: pgcType ?? _pgcType,
        videoType: videoType ?? _videoType,
      );
    }

    switch (type) {
      case .playing:
        if (progress - _heartDuration >= 5) {
          _heartDuration = progress;
          return send();
        }
      case .status:
        if (progress - _heartDuration >= 2) {
          _heartDuration = progress;
          return send();
        }
      case .completed:
        if (playerStatus.isCompleted &&
            (durationInMilliseconds - positionInMilliseconds) <= 1000) {
          progress = -1;
        }
        return send();
    }
    return null;
  }

  void setPlayRepeat(PlayRepeat type) {
    playRepeat = type;
    if (!tempPlayerConf) video.put(VideoBoxKey.playRepeat, type.index);
  }

  void putSubtitleSettings() {
    setting.putAllNE({
      SettingBoxKey.subtitleFontScale: subtitleFontScale,
      SettingBoxKey.subtitleFontScaleFS: subtitleFontScaleFS,
      SettingBoxKey.subtitlePaddingH: subtitlePaddingH,
      SettingBoxKey.subtitlePaddingB: subtitlePaddingB,
      SettingBoxKey.subtitleBgOpacity: subtitleBgOpacity,
      SettingBoxKey.subtitleStrokeWidth: subtitleStrokeWidth,
      SettingBoxKey.subtitleFontWeight: subtitleFontWeight,
    });
  }

  bool _isCloseAll = false;
  bool get isCloseAll => _isCloseAll;

  Future<void>? resetScreenRotation() {
    if (horizontalScreen) {
      return fullMode();
    } else {
      return portraitUpMode();
    }
  }

  void onCloseAll() {
    _isCloseAll = true;
    if (PlatformUtils.isDesktop) exitDesktopFullScreen();
    dispose();
    Get.until((route) => route.isFirst);
  }

  void dispose() {
    // 每次减1，最后销毁
    resetScreenRotation();
    cancelLongPressTimer();
    if (!_isCloseAll && _playerCount > 1) {
      _playerCount -= 1;
      _heartDuration = 0;
      return;
    }

    _playerCount = 0;
    if (removeSafeArea) {
      showSystemBar();
    }
    danmakuController = null;
    _stopOrientationListener();
    _disableAutoEnterPip();
    setPlayCallBack(null);
    dmState.clear();
    if (showSeekPreview) {
      _clearPreview();
    }
    if (Platform.isAndroid) {
      AndroidHelper$ToDart.onUserLeaveHint = null;
    } else if (Platform.isIOS) {
      IOSPipHelper.dispose();
    }
    _timer?.cancel();
    // _position.close();
    // _playerEventSubs?.cancel();
    // _sliderPosition.close();
    // _sliderTempPosition.close();
    // _isSliderMoving.close();
    // _duration.close();
    // _buffered.close();
    // _showControls.close();
    // _controlsLock.close();

    // playerStatus.close();
    // dataStatus.close();

    if (PlatformUtils.isDesktop && isAlwaysOnTop.value) {
      WindowController.instance.window?.isAlwaysOnTop = false;
    }

    _removeListeners();
    _positionListeners.clear();
    _statusListeners.clear();
    _stopWakeLockTimer();
    WakelockPlus.disable();
    if (kDebugMode) {
      debugPrint('dispose player');
    }
    _videoPlayerController?.dispose();
    _videoPlayerController = null;
    _videoController = null;
    _instance = null;
    // 播放器解绑：丢掉未消费的中断恢复意图，避免换页后拿陈旧意图给新播放器起播。
    audioSessionHandler?.onPlayerDetached();
    videoPlayerServiceHandler?.clear();
  }

  static void updatePlayCount() {
    if (_instance?._playerCount == 1) {
      _instance?.dispose();
    } else {
      _instance?._playerCount -= 1;
    }
  }

  void setContinuePlayInBackground() {
    continuePlayInBackground.toggle();
    if (!tempPlayerConf) {
      setting.put(
        SettingBoxKey.continuePlayInBackground,
        continuePlayInBackground.value,
      );
    }
  }

  late final Map<String, ui.Image?> previewCache = {};
  LoadingState<VideoShotData>? videoShot;
  double? hoverDx;
  late final RxBool showPreview = false.obs;
  late final showSeekPreview = Pref.showSeekPreview;
  late final previewIndex = RxnInt();

  void updatePreviewIndex(int seconds) {
    if (videoShot == null) {
      videoShot = LoadingState.loading();
      getVideoShot();
      return;
    }
    if (videoShot case Success(:final response)) {
      showPreview.value = true;
      final index = max(
        0,
        (response.index.where((item) => item <= seconds).length - 2),
      );
      if (previewIndex.value != index) {
        previewIndex.value = index;
      } else if (hoverDx != null) {
        previewIndex.refresh();
      }
    }
  }

  void hidePreviewIfNeeded() {
    if (showSeekPreview) {
      hidePreview();
    }
  }

  void hidePreview() {
    hoverDx = null;
    showPreview.value = false;
  }

  void _clearPreview() {
    hidePreview();
    previewIndex.value = null;
    videoShot = null;
    for (final i in previewCache.values) {
      i?.dispose();
    }
    previewCache.clear();
  }

  Future<void> getVideoShot() async {
    videoShot = await VideoHttp.videoshot(bvid: bvid, cid: cid!);
  }

  int _screenshotState = 0;
  Future<void> takeScreenshot() async {
    if (_screenshotState > 0) return;
    _screenshotState = 1;
    SmartDialog.showToast('截图中');
    final image = await videoPlayerController?.screenshot();
    if (image != null) {
      SmartDialog.showToast('点击弹窗或按 Enter 保存截图');
      await showDialog(
        context: Get.context!,
        requestFocus: true,
        builder: (context) {
          Future<void> save() async {
            if (_screenshotState > 1) return;
            _screenshotState = 2;
            final bytes = await image.toByteData(format: .png);
            if (bytes != null) {
              final time = DurationUtils.formatDuration(
                positionInMilliseconds / 1000,
              ).replaceAll(':', '-');
              ImageUtils.saveByteImg(
                bytes: bytes.buffer.asUint8List(),
                fileName: 'screenshot_${cid}_$time',
              );
            } else {
              SmartDialog.showToast('保存失败');
            }
            Get.back();
          }

          return Focus(
            autofocus: true,
            onKeyEvent: (node, event) {
              if (event is KeyDownEvent) {
                final key = event.logicalKey;
                if (key == .keyS || key == .enter || key == .numpadEnter) {
                  save();
                  return .handled;
                }
              }
              return .ignored;
            },
            child: GestureDetector(
              onTap: save,
              child: Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: min(MediaQuery.widthOf(context) / 3, 350),
                    ),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(
                          width: 5,
                          color: ColorScheme.of(context).surface,
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(5),
                        child: RawImage(image: image),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
      image.dispose();
    } else {
      SmartDialog.showToast('截图失败');
    }
    _screenshotState = 0;
  }

  void onPopInvokedWithResult(bool didPop, Object? result) {
    if (didPop) {
      if (playerStatus.isPlaying) {
        pause();
      }

      setPlayCallBack(null);

      if (Platform.isAndroid && _playerCount <= 1) {
        _disableAutoEnterPip();
        if (!setSystemBrightness) {
          ScreenBrightnessPlatform.instance.resetApplicationScreenBrightness();
        }
      }

      return;
    }

    if (controlsLock.value) {
      onLockControl(false);
      return;
    }
    if (isDesktopPip) {
      exitDesktopPip();
      return;
    }
    if (isFullScreen.value) {
      triggerFullScreen(status: false);
      return;
    }
    Get.back();
  }
}
