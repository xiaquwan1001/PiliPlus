import 'dart:async';
import 'dart:io' show Platform;

import 'package:piliplusplus/common/constants.dart';
import 'package:piliplusplus/common/widgets/dialog/simple_dialog_option.dart';
import 'package:piliplusplus/grpc/audio.dart';
import 'package:piliplusplus/grpc/bilibili/app/listener/v1.pb.dart'
    show
        DetailItem,
        PlayURLResp,
        PlaylistSource,
        PlayInfo,
        ThumbUpReq_ThumbType,
        ListOrder,
        DashItem,
        ResponseUrl;
import 'package:piliplusplus/http/browser_ua.dart';
import 'package:piliplusplus/http/constants.dart';
import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/models/common/audio_normalization.dart';
import 'package:piliplusplus/models/video/play/url.dart' as http_model show Volume;
import 'package:piliplusplus/pages/common/common_intro_controller.dart'
    show FavMixin;
import 'package:piliplusplus/pages/dynamics_repost/view.dart';
import 'package:piliplusplus/pages/main_reply/view.dart';
import 'package:piliplusplus/pages/sponsor_block/block_mixin.dart';
import 'package:piliplusplus/pages/video/controller.dart';
import 'package:piliplusplus/pages/video/introduction/ugc/widgets/triple_mixin.dart';
import 'package:piliplusplus/plugin/pl_player/controller.dart';
import 'package:piliplusplus/plugin/pl_player/models/play_repeat.dart';
import 'package:piliplusplus/plugin/pl_player/models/play_status.dart';
import 'package:piliplusplus/plugin/pl_player/utils/error_report_gate.dart';
import 'package:piliplusplus/plugin/pl_player/utils/player_error_policy.dart';
import 'package:piliplusplus/services/service_locator.dart';
import 'package:piliplusplus/services/shutdown_timer_service.dart';
import 'package:piliplusplus/utils/accounts.dart';
import 'package:piliplusplus/utils/android/android_helper.dart';
import 'package:piliplusplus/utils/connectivity_utils.dart';
import 'package:piliplusplus/utils/extension/iterable_ext.dart';
import 'package:piliplusplus/utils/extension/num_ext.dart';
import 'package:piliplusplus/utils/global_data.dart';
import 'package:piliplusplus/utils/id_utils.dart';
import 'package:piliplusplus/utils/page_utils.dart';
import 'package:piliplusplus/utils/platform_utils.dart';
import 'package:piliplusplus/utils/share_utils.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:piliplusplus/utils/storage_key.dart';
import 'package:piliplusplus/utils/storage_pref.dart';
import 'package:piliplusplus/utils/utils.dart';
import 'package:piliplusplus/utils/video_utils.dart';
import 'package:fixnum/fixnum.dart' show Int64;
import 'package:flutter/foundation.dart' show VoidCallback, kDebugMode;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

/// 响应所属的代际是否已被更新的切歌请求取代（F1-11）。
///
/// 弱网连点「下一首」时两个 playurl 请求会乱序返回；旧响应若照常落地，
/// 就会「播 A 显示 B」（标题/封面/点赞/收藏都作用到错项目）。
bool isStaleResponse(int requestGeneration, int currentGeneration) =>
    requestGeneration != currentGeneration;

/// 从 playurl 响应里挑出音源地址列表；`null` = 没有可用音源（F1-12）。
///
/// 旧实现三处裸 `return`（无 playerInfo / audios 空 / durls 空）后
/// `_queryPlayUrl` 无条件 `return true`：无音源被当成成功，`onSuccess` 照跑
/// ⇒ 标题/封面换了而声音没换，且无提示不重试。
List<String>? pickAudioPlayUrls(
  PlayURLResp data, {
  required int cacheAudioQa,
}) {
  final playInfo = data.playerInfo.values.firstOrNull;
  if (playInfo == null) return null;
  if (playInfo.hasPlayDash()) {
    final audios = playInfo.playDash.audio;
    if (audios.isEmpty) return null;
    return audios.findTargetMedia((e) => e.id, cacheAudioQa).playUrls.toList();
  }
  if (playInfo.hasPlayUrl()) {
    final durls = playInfo.playUrl.durl;
    if (durls.isEmpty) return null;
    return durls.first.playUrls.toList();
  }
  return null;
}

class AudioController extends GetxController
    with
        GetTickerProviderStateMixin,
        TripleMixin,
        FavMixin,
        BlockConfigMixin,
        BlockMixin,
        AudioNormalizationMixin {
  late Int64 id;
  late Int64 oid;
  late List<Int64> subId;
  late int itemType;
  Int64? extraId;
  late final PlaylistSource from;
  @override
  late final bool isUgc = itemType == 1;

  final audioItem = Rxn<DetailItem>();

  bool _hasInit = false;
  @override
  Player? player;
  late int cacheAudioQa;

  late bool isDragging = false;
  final RxInt position = RxInt(0);
  final RxInt duration = RxInt(0);

  late final AnimationController animController;

  List<StreamSubscription>? _subscriptions;

  int? index;
  List<DetailItem>? playlist;

  late double speed = 1.0;

  void setSpeed(double value) {
    if (player case final player?) {
      speed = value;
      player.setRate(value);
      _updatePlaybackState();
    }
  }

  late final Rx<PlayRepeat> playMode = Pref.audioPlayMode.obs;

  @override
  late final isLogin = Accounts.main.isLogin;

  Duration? _start;
  VideoDetailController? _videoDetailController;

  String? _prev;
  String? _next;
  bool get reachStart => _prev == null;

  ListOrder order = ListOrder.ORDER_NORMAL;

  double? _lastVolume;
  late final RxDouble desktopVolume = RxDouble(Pref.desktopVolume);

  Timer? _statusTimer;

  void _startStatusTimer() {
    _statusTimer?.cancel();
    _statusTimer = Timer(
      const Duration(milliseconds: 500),
      _updatePlaybackState,
    );
  }

  void _stopStatusTimer() {
    _statusTimer?.cancel();
    _statusTimer = null;
  }

  void toggleVolume() {
    if (_lastVolume == null) {
      _lastVolume = desktopVolume.value;
      setVolume(0, clearLastVolme: false);
    } else {
      setVolume(_lastVolume!);
    }
  }

  void setVolume(double volume, {bool clearLastVolme = true}) {
    if (clearLastVolme) {
      _lastVolume = null;
    }
    desktopVolume.value = volume;
    setVolumeCapped(player, volume);
  }

  void syncVolume([_]) {
    final volume = desktopVolume.value;
    PlPlayerController.instance
      ?..volume.value = volume
      ..setVolumeCapped(player, volume);
    GStorage.setting.put(SettingBoxKey.desktopVolume, volume.toPrecision(3));
  }

  @override
  void onInit() {
    super.onInit();
    final args = Get.arguments;
    oid = Int64(args['oid']);
    final id = args['id'];
    this.id = id != null ? Int64(id) : oid;
    subId = (args['subId'] as List<int>?)?.map(Int64.new).toList() ?? [oid];
    itemType = args['itemType'];
    from = args['from'];
    _start = args['start'];
    final int? extraId = args['extraId'];
    if (extraId != null) {
      this.extraId = Int64(extraId);
    }
    if (args['heroTag'] case String heroTag) {
      try {
        _videoDetailController = Get.find<VideoDetailController>(tag: heroTag);
      } catch (_) {}
    }

    _queryPlayList(isInit: true);

    final String? audioUrl = args['audioUrl'];
    final hasAudioUrl = audioUrl != null;
    if (hasAudioUrl) {
      _querySponsorBlock();
      _onOpenMedia(
        audioUrl,
        ua: BrowserUa.pc,
        referer: HttpString.baseUrl,
        volume: _videoDetailController?.volume,
      );
    }
    ConnectivityUtils.isWiFi.then((isWiFi) {
      cacheAudioQa = isWiFi ? Pref.defaultAudioQa : Pref.defaultAudioQaCellular;
      if (!hasAudioUrl) {
        _reloadPlayUrl();
      }
    }).catchError((Object err) {
      // 取不到网络类型不该让首播卡住：退回蜂窝音质继续取地址
      cacheAudioQa = Pref.defaultAudioQaCellular;
      if (!hasAudioUrl) _reloadPlayUrl();
    });
    videoPlayerServiceHandler
      ?..onPlay = onPlay
      ..onPause = onPause
      ..onSeek = onSeek
      ..onSkipToNext = playNext
      ..onSkipToPrevious = playPrev
      ..isPlaying = () => player?.state.playing ?? false;

    animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );

    if (shutdownTimerService.isActive) {
      shutdownTimerService
        ..onPause = onPause
        ..isPlaying = isPlaying;
    }
  }

  bool isPlaying() {
    return player?.state.playing ?? false;
  }

  Future<void>? onPlay() async {
    if (player == null) return;
    await player?.play();
    await audioSessionHandler?.setActive(true);
  }

  Future<void>? onPause() async {
    if (player == null) return;
    await player?.pause();
    await audioSessionHandler?.setActive(false);
  }

  Future<void>? playOrPause() {
    if (player == null) return null;
    if (player!.state.playing) {
      return onPause();
    } else {
      return onPlay();
    }
  }

  Future<void>? onSeek(Duration duration) {
    _updatePlaybackState(position: duration);
    return player?.seek(duration);
  }

  void _updateCurrItem(DetailItem item) {
    audioItem.value = item;
    hasLike.value = item.stat.hasLike_7;
    coinNum.value = item.stat.hasCoin_8 ? 2 : 0;
    hasFav.value = item.stat.hasFav;
    videoPlayerServiceHandler?.onVideoDetailChange(
      item,
      (subId.firstOrNull ?? oid).toInt(),
      hashCode.toString(),
    );
  }

  Future<void> _queryPlayList({
    bool isInit = false,
    bool isLoadPrev = false,
    bool isLoadNext = false,
  }) async {
    final res = await AudioGrpc.audioPlayList(
      id: id,
      oid: isInit ? oid : null,
      subId: isInit ? subId : null,
      itemType: isInit ? itemType : null,
      from: isInit ? from : null,
      next: isLoadPrev
          ? _prev
          : isLoadNext
          ? _next
          : null,
      extraId: extraId,
      order: order,
    );
    if (res case Success(:final response)) {
      if (isInit) {
        late final paginationReply = response.paginationReply;
        _prev = response.reachStart ? null : paginationReply.prev;
        _next = response.reachEnd ? null : paginationReply.next;
        final index = response.list.indexWhere((e) => e.item.oid == oid);
        if (index != -1) {
          this.index = index;
          _updateCurrItem(response.list[index]);
          playlist = response.list;
        }
      } else if (isLoadPrev) {
        _prev = response.reachStart ? null : response.paginationReply.prev;
        if (response.list.isNotEmpty) {
          index += response.list.length;
          playlist?.insertAll(0, response.list);
        }
      } else if (isLoadNext) {
        _next = response.reachEnd ? null : response.paginationReply.next;
        if (response.list.isNotEmpty) {
          playlist?.addAll(response.list);
        }
      }
    } else {
      res.toast();
    }
  }

  @pragma('vm:notify-debugger-on-exception')
  void _querySponsorBlock() {
    if (isUgc && enableSponsorBlock) {
      try {
        final bvid = IdUtils.av2bv(oid.toInt());
        final cid = subId.first.toInt();
        querySponsorBlock(bvid: bvid, cid: cid);
      } catch (_) {}
    }
  }

  /// playurl 重试预算：`_queryPlayUrl` 的异常重试与 `_onPlayerError`
  /// 的流错误重试共用同一计数，避免两层各数一套导致无限重试。
  /// 仅在新音频（playIndex/playNext/onInit）时清零。
  int _playUrlAttempts = 0;
  bool _playUrlExhausted = false;
  Timer? _playUrlRetryTimer;

  /// 音源代际：每次切歌（`playIndex` / 切 P）递增，在飞响应按它作废旧请求。
  int _playGen = 0;

  /// 报错去重闸门（F1-13），与视频侧 `pl_player` 共用同一实现。
  final _errorGate = ErrorReportGate();

  /// 新一代音源请求：作废旧代际、重置重试预算与「一说就够」的报错闸门。
  void _beginPlayGeneration() {
    _playGen++;
    _resetPlayUrlBudget();
    _errorGate.resetForNewMedia();
  }

  void _resetPlayUrlBudget() {
    _playUrlAttempts = 0;
    _playUrlExhausted = false;
    _playUrlRetryTimer?.cancel();
    _playUrlRetryTimer = null;
  }

  Future<bool> _queryPlayUrl() async {
    _querySponsorBlock();
    final generation = _playGen;
    try {
      final res = await AudioGrpc.audioPlayUrl(
        itemType: itemType,
        oid: oid,
        subId: subId,
      );
      // 切歌后到达的旧响应一律丢弃（F1-11），也不拿它的失败态去打抗。
      if (isStaleResponse(generation, _playGen) || isClosed) return false;
      if (res case Success(:final response)) {
        if (!_onPlay(response)) {
          SmartDialog.showToast('该音频暂无可用音源');
          return false;
        }
        return true;
      }
      res.toast();
      return false;
    } catch (err) {
      final decision = PlayerErrorPolicy.decideRetry(
        PlayerErrorKind.transient,
        _playUrlAttempts,
      );
      if (!decision.shouldRetry || isClosed) {
        _playUrlExhausted = true;
        SmartDialog.showToast('获取音频播放地址失败，请检查网络');
        if (kDebugMode) debugPrint('audio playUrl error: $err');
        return false;
      }
      _playUrlAttempts += 1;
      await Future<void>.delayed(decision.delay!);
      if (isClosed) return false;
      return _queryPlayUrl();
    }
  }

  /// 播放错误分类：地址失效/网络抖动 → 有界退避后重取 playurl；
  /// 解码器 → 提示；其余仅上报。[PlayerErrorPolicy] 与视频链路共用规则。
  void _onPlayerError(String event) {
    final kind = PlayerErrorPolicy.classifyPlayerError(event);
    switch (kind) {
      case PlayerErrorKind.codec:
        // 解码器错误会在每次 open 重试时重发，每媒体只说一次（F1-13）。
        if (_errorGate.oncePerMedia('hintCodec')) {
          SmartDialog.showToast('无法加载解码器, $event，可能会切换至软解');
        }
      case PlayerErrorKind.urlInvalid:
      case PlayerErrorKind.transient:
        _schedulePlayUrlRetry(kind);
      case PlayerErrorKind.other:
        if (!kDebugMode && _errorGate.shouldReport('event:$event')) {
          Utils.reportError(event);
        }
    }
  }

  /// 统一的重试入口：流错误、playurl 异常、打开 media 失败共用
  /// [_playUrlAttempts] 预算与同一个可取消 Timer。
  void _schedulePlayUrlRetry(PlayerErrorKind kind) {
    if (_playUrlExhausted || _playUrlRetryTimer != null) return;
    final decision = PlayerErrorPolicy.decideRetry(kind, _playUrlAttempts);
    if (!decision.shouldRetry) {
      _playUrlExhausted = true;
      SmartDialog.showToast('音频加载失败，已停止自动重试');
      return;
    }
    _playUrlAttempts += 1;
    _playUrlRetryTimer = Timer(decision.delay!, () {
      _playUrlRetryTimer = null;
      if (isClosed) return;
      SmartDialog.showToast(
        kind == PlayerErrorKind.urlInvalid
            ? '播放地址已失效，正在重新获取'
            : '音频加载失败，重试中',
      );
      _reloadPlayUrl();
    });
  }

  /// playurl 重取（调用方不 await）：`_queryPlayUrl` 内部已 `try/catch` 全包并
  /// 返回 bool，重试用尽也只返回 false，因此这里没有会冒泡的异常——下面的
  /// catch 仅是防御性兜底（不是「异常在这里落地成统一预算重试」的那层）。
  Future<void> _reloadPlayUrl({VoidCallback? onSuccess}) async {
    try {
      final ok = await _queryPlayUrl();
      if (!ok || isClosed) return;
      onSuccess?.call();
    } catch (err, stackTrace) {
      // 防御性：_queryPlayUrl 目前不抛，新增抛异常路径时别让 Future 静默失败。
      if (kDebugMode) debugPrint('audio playurl error: $err\n$stackTrace');
      if (!isClosed) _schedulePlayUrlRetry(PlayerErrorKind.transient);
    }
  }

  bool _onPlay(PlayURLResp data) {
    final PlayInfo? playInfo = data.playerInfo.values.firstOrNull;
    if (playInfo == null) return false;
    final playUrls = pickAudioPlayUrls(data, cacheAudioQa: cacheAudioQa);
    if (playUrls == null) return false;
    http_model.Volume? volume;
    if (playInfo.hasVolume()) {
      final volumeInfo = playInfo.volume;
      volume = http_model.Volume(
        measuredI: volumeInfo.measuredI,
        measuredLra: volumeInfo.measuredLra,
        measuredTp: volumeInfo.measuredTp,
        measuredThreshold: volumeInfo.measuredThreshold,
        targetOffset: volumeInfo.targetOffset,
        targetI: volumeInfo.targetI,
        targetTp: volumeInfo.targetTp,
      );
    }
    position.value = 0;
    _onOpenMedia(VideoUtils.getCdnUrl(playUrls), volume: volume);
    return true;
  }

  /// 打开 media。失败（Player.create / open 抛异常）时进入统一重试预算，
  /// 而不是让一个没人 await 的 Future 抛未捕获异步异常
  /// （表现为「点了没声音也没提示」）。
  Future<void> _onOpenMedia(
    String url, {
    String ua = Constants.userAgentApp,
    String? referer,
    http_model.Volume? volume,
  }) async {
    final generation = _playGen;
    _warnProxyChanged();
    try {
      await _initPlayerIfNeeded();
      // 建播放器期间又切了歌：旧音源不得盖掉新一代（F1-11）。
      if (player == null || isClosed || isStaleResponse(generation, _playGen)) {
        return;
      }
      player!.setMediaHeader(
        userAgent: ua,
        // mpv cannot clear referer option
        headers: {'Referer': ?referer},
      );
      await player!.open(
        Media(url, start: _start, extras: audioFilterExtras(volume)),
        play: false,
      );
      await onPlay();
      _start = null;
    } catch (err, stackTrace) {
      if (isClosed) return;
      if (kDebugMode) debugPrint('audio open media failed: $err\n$stackTrace');
      _schedulePlayUrlRetry(PlayerErrorKind.transient);
    }
  }

  PlayerStatus _playerStatus = .paused;
  void _updatePlaybackState({Duration? position, String? debugLabel}) {
    videoPlayerServiceHandler?.onUpdateState(
      _playerStatus,
      false,
      false,
      position: position ?? player!.state.position,
      speed: speed,
      debugLabel: debugLabel,
    );
  }

  bool _initializing = false;

  /// `Player.create` 时实际下发给 mpv 的 `--http-proxy`（空串 = 直连），
  /// 代理只在建 Player 时生效，改设置后靠 [_warnProxyChanged] 提示。
  String? _appliedProxy;

  /// 代理变更提示是否已经发过（每次重建 Player 时随 [_appliedProxy] 复位）。
  bool _proxyWarned = false;

  void _warnProxyChanged() {
    if (_proxyWarned) return;
    final applied = _appliedProxy;
    if (applied == null) return;
    if ((VideoUtils.mpvProxyOptions()['http-proxy'] ?? '') == applied) return;
    _proxyWarned = true;
    SmartDialog.showToast(
      '代理设置已修改，重新进入播放页后生效',
      displayTime: const Duration(seconds: 3),
    );
  }

  Future<void> _initPlayerIfNeeded() async {
    if (_hasInit || _initializing) return;
    _initializing = true;
    assert(player == null);
    final proxyOptions = VideoUtils.mpvProxyOptions();
    final Player created;
    try {
      created = await Player.create(
        configuration: PlayerConfiguration(
          options: {
            if (Platform.isAndroid) 'ao': Pref.audioOutput,
            ...Pref.initBuffer(),
            ...proxyOptions,
          },
        ),
      );
    } finally {
      _initializing = false;
    }
    _appliedProxy = proxyOptions['http-proxy'] ?? '';
    // 新 Player 才重新比对一次：旧的一次性提示标记随之复位。
    _proxyWarned = false;
    player = created;
    // create 成功后才置位：失败时允许下次重新初始化
    _hasInit = true;
    if (isClosed) {
      player!.dispose();
      player = null;
      return;
    }
    // >100% 的音量走 af 增益+限幅，避免直接放大 mpv volume 导致削波
    await setVolumeCapped(
      player,
      PlatformUtils.isDesktop ? desktopVolume.value : Pref.playerVolume / 100,
    );
    final stream = player!.stream;
    _subscriptions = [
      stream.position.listen((position) {
        if (isDragging) return;
        final seconds = position.inSeconds;
        if (seconds != this.position.value) {
          if (seconds == 0 && _playerStatus.isPlaying) {
            _updatePlaybackState(position: position);
          }
          this.position.value = seconds;
          _videoDetailController?.playedTime = position;
          // retry 后确实播起来了（跑过 10s）→ 恢复预算，避免长会话耗尽
          if (_playUrlAttempts > 0 &&
              _playUrlRetryTimer == null &&
              seconds >= 10) {
            _resetPlayUrlBudget();
          }
        }
      }),
      stream.duration.listen((duration) {
        this.duration.value = duration.inSeconds;
      }),
      stream.playing.listen((playing) {
        if (playing) {
          animController.forward();
          _playerStatus = .playing;
          _stopStatusTimer();
          _updatePlaybackState();
        } else {
          animController.reverse();
          _playerStatus = .paused;
          _startStatusTimer();
        }
      }),
      stream.buffering.listen((bool buffering) {
        if (!_playerStatus.isCompleted) {
          _stopStatusTimer();
          _updatePlaybackState();
        }
      }),
      stream.error.listen(_onPlayerError),
      stream.completed.listen((completed) {
        _videoDetailController?.playedTime = player!.state.duration;
        if (completed) {
          _playerStatus = .completed;
          _startStatusTimer();
          if (shutdownTimerService.isWaiting) {
            shutdownTimerService.handleWaiting();
          } else {
            switch (playMode.value) {
              case PlayRepeat.pause:
                break;
              case PlayRepeat.listOrder:
                playNext(nextPart: true);
                break;
              case PlayRepeat.singleCycle:
                onPlay();
                break;
              case PlayRepeat.listCycle:
                if (!playNext(nextPart: true)) {
                  if (index != null && index != 0 && playlist != null) {
                    playIndex(0);
                  } else {
                    onPlay();
                  }
                }
                break;
              case PlayRepeat.autoPlayRelated:
                break;
            }
          }
        }
      }),
    ];
  }

  @override
  Future<void> actionLikeVideo() async {
    if (!isLogin) {
      SmartDialog.showToast('账号未登录');
      return;
    }
    final newVal = !hasLike.value;
    final res = await AudioGrpc.audioThumbUp(
      oid: oid,
      subId: subId,
      itemType: itemType,
      type: newVal
          ? ThumbUpReq_ThumbType.LIKE
          : ThumbUpReq_ThumbType.CANCEL_LIKE,
    );
    if (res case Success(:final response)) {
      hasLike.value = newVal;
      try {
        audioItem.value!.stat
          ..hasLike_7 = newVal
          ..like += newVal ? 1 : -1;
        audioItem.refresh();
      } catch (_) {}
      SmartDialog.showToast(response.message);
    } else {
      res.toast();
    }
  }

  @override
  Future<void> actionTriple() async {
    if (!isLogin) {
      SmartDialog.showToast('账号未登录');
      return;
    }
    final res = await AudioGrpc.audioTripleLike(
      oid: oid,
      subId: subId,
      itemType: itemType,
    );
    if (res case Success(:final response)) {
      hasLike.value = true;
      if (response.coinOk && !hasCoin) {
        coinNum.value = 2;
        GlobalData().afterCoin(2);
        try {
          audioItem.value!.stat
            ..hasCoin_8 = true
            ..coin += 2;
          audioItem.refresh();
        } catch (_) {}
      }
      hasFav.value = true;
      if (!hasCoin) {
        SmartDialog.showToast('投币失败');
      } else {
        SmartDialog.showToast('三连成功');
      }
    } else {
      res.toast();
    }
  }

  @override
  int get copyright => audioItem.value?.arc.copyright ?? 1;

  @override
  Future<void> onPayCoin(int coin, bool coinWithLike) async {
    final res = await AudioGrpc.audioCoinAdd(
      oid: oid,
      subId: subId,
      itemType: itemType,
      num: coin,
      thumbUp: coinWithLike,
    );
    if (res.isSuccess) {
      final updateLike = !hasLike.value && coinWithLike;
      if (updateLike) {
        hasLike.value = true;
      }
      coinNum.value += coin;
      try {
        final stat = audioItem.value!.stat
          ..hasCoin_8 = true
          ..coin += coin;
        if (updateLike) {
          stat
            ..hasLike_7 = true
            ..like += 1;
        }
        audioItem.refresh();
      } catch (_) {}
      GlobalData().afterCoin(coin);
    } else {
      res.toast();
    }
  }

  @override
  void showFavBottomSheet(BuildContext context, {bool isLongPress = false}) {
    if (!isLogin) {
      SmartDialog.showToast('账号未登录');
      return;
    }
    if (enableQuickFav) {
      if (!isLongPress) {
        actionFavVideo(isQuick: true);
      } else {
        PageUtils.showFavBottomSheet(context: context, ctr: this);
      }
    } else if (!isLongPress) {
      PageUtils.showFavBottomSheet(context: context, ctr: this);
    }
  }

  void showReply() {
    MainReplyPage.toMainReplyPage(
      oid: oid.toInt(),
      replyType: isUgc ? 1 : 14,
    );
  }

  void actionShareVideo(BuildContext context) {
    final audioUrl = isUgc
        ? '${HttpString.baseUrl}/video/${IdUtils.av2bv(oid.toInt())}'
        : '${HttpString.baseUrl}/audio/au$oid';
    showDialog(
      context: context,
      builder: (_) => SimpleDialog(
        clipBehavior: Clip.hardEdge,
        contentPadding: const EdgeInsets.symmetric(vertical: 12),
        children: [
          DialogOption(
            child: const Text('复制链接', style: TextStyle(fontSize: 14)),
            onPressed: () {
              Get.back();
              Utils.copyText(audioUrl);
            },
          ),
          DialogOption(
            child: const Text('其它app打开', style: TextStyle(fontSize: 14)),
            onPressed: () {
              Get.back();
              PiliAndroidHelper.openUrl(audioUrl);
            },
          ),
          if (PlatformUtils.isMobile)
            DialogOption(
              child: const Text('分享视频', style: TextStyle(fontSize: 14)),
              onPressed: () {
                Get.back();
                if (audioItem.value case DetailItem(
                  :final arc,
                  :final owner,
                )) {
                  ShareUtils.shareText(
                    '${arc.title} '
                    'UP主: ${owner.name}'
                    ' - $audioUrl',
                  );
                }
              },
            ),
          if (isLogin)
            DialogOption(
              child: const Text('分享至动态', style: TextStyle(fontSize: 14)),
              onPressed: () {
                Get.back();
                if (audioItem.value case DetailItem(
                  :final arc,
                  :final owner,
                )) {
                  showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    useSafeArea: true,
                    builder: (context) => RepostPanel(
                      rid: oid.toInt(),
                      dynType: isUgc ? 8 : 256,
                      pic: arc.cover,
                      title: arc.title,
                      uname: owner.name,
                    ),
                  );
                }
              },
            ),
          if (isUgc && isLogin)
            DialogOption(
              child: const Text('分享至消息', style: TextStyle(fontSize: 14)),
              onPressed: () {
                Get.back();
                if (audioItem.value case DetailItem(
                  :final arc,
                  :final owner,
                )) {
                  try {
                    PageUtils.pmShare(
                      context,
                      content: {
                        "id": oid.toString(),
                        "title": arc.title,
                        "headline": arc.title,
                        "source": 5,
                        "thumb": arc.cover,
                        "author": owner.name,
                        "author_id": owner.mid.toString(),
                      },
                    );
                  } catch (e) {
                    SmartDialog.showToast(e.toString());
                  }
                }
              },
            ),
        ],
      ),
    );
  }

  bool playPrev() {
    if (index != null && playlist != null && player != null) {
      final prev = index! - 1;
      if (prev >= 0) {
        playIndex(prev);
        return true;
      }
    }
    return false;
  }

  bool playNext({bool nextPart = false}) {
    if (nextPart) {
      _beginPlayGeneration();
      if (audioItem.value case DetailItem(:final parts)) {
        if (parts.length > 1) {
          final subId = this.subId.firstOrNull;
          final nextIndex = parts.indexWhere((e) => e.subId == subId) + 1;
          if (nextIndex != 0 && nextIndex < parts.length) {
            final nextPart = parts[nextIndex];
            oid = nextPart.oid;
            this.subId = [nextPart.subId];
            _reloadPlayUrl(onSuccess: () => _videoDetailController = null);
            return true;
          }
        }
      }
    }
    if (index != null && playlist != null && player != null) {
      final next = index! + 1;
      if (next < playlist!.length) {
        if (next == playlist!.length - 1 && _next != null) {
          _queryPlayList(isLoadNext: true);
        }
        playIndex(next);
        return true;
      }
    }
    return false;
  }

  void playIndex(int index, {List<Int64>? subId}) {
    if (index == this.index && subId == null) return;
    _beginPlayGeneration();
    this.index = index;
    final audioItem = playlist![index];
    final item = audioItem.item;
    oid = item.oid;
    this.subId =
        subId ??
        (item.subId.isNotEmpty ? item.subId : [audioItem.parts.first.subId]);
    itemType = item.itemType;
    _reloadPlayUrl(
      onSuccess: () {
        _videoDetailController = null;
        _updateCurrItem(audioItem);
      },
    );
  }

  @override
  (Object, int) get getFavRidType => (oid, isUgc ? 2 : 12);

  @override
  void updateFavCount(int count) {
    try {
      audioItem.value!.stat
        ..hasFav = count > 0
        ..favourite += count;
      audioItem.refresh();
    } catch (_) {}
  }

  Future<void> loadPrev(BuildContext context) async {
    if (_prev == null) return;
    final length = playlist!.length;
    await _queryPlayList(isLoadPrev: true);
    if (length != playlist!.length && context.mounted) {
      (context as Element).markNeedsBuild();
    }
  }

  Future<void> loadNext(BuildContext context) async {
    if (_next == null) return;
    final length = playlist!.length;
    await _queryPlayList(isLoadNext: true);
    if (length != playlist!.length && context.mounted) {
      (context as Element).markNeedsBuild();
    }
  }

  void onChangeOrder(ListOrder value) {
    if (order != value) {
      order = value;
      _queryPlayList(isInit: true);
    }
  }

  @override
  BlockConfigMixin get blockConfig => this;

  @override
  int get currPosInMilliseconds => player?.state.position.inMilliseconds ?? 0;

  @override
  int? get timeLength => player?.state.duration.inMilliseconds ?? 0;

  @override
  Future<void>? seekTo(Duration duration) => onSeek(duration);

  @override
  bool get autoPlay => true;

  @override
  bool get preInitPlayer => true;

  @override
  void onClose() {
    _stopStatusTimer();
    _playUrlRetryTimer?.cancel();
    _playUrlRetryTimer = null;
    // 只清回调与属于本页的「等播完」等待态；定时关闭是全局设置，
    // 不能因为关掉音频页就把 deadline 静默取消（B2-04）。
    shutdownTimerService
      ..onPause = null
      ..isPlaying = null
      ..onMediaDetached();
    videoPlayerServiceHandler
      ?..onPlay = null
      ..onPause = null
      ..onSeek = null
      ..onSkipToNext = null
      ..onSkipToPrevious = null
      ..isPlaying = null
      ..onVideoDetailDispose(hashCode.toString())
      ..clearIfNeeded();
    _subscriptions?.forEach((e) => e.cancel());
    _subscriptions?.clear();
    _subscriptions = null;
    player?.dispose();
    player = null;
    animController.dispose();
    super.onClose();
  }
}

extension on DashItem {
  Iterable<String> get playUrls sync* {
    yield baseUrl;
    yield* backupUrl;
  }
}

extension on ResponseUrl {
  Iterable<String> get playUrls sync* {
    yield url;
    yield* backupUrl;
  }
}
