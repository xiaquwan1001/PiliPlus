import 'dart:async';

import 'package:piliplusplus/plugin/pl_player/controller.dart';
import 'package:piliplusplus/plugin/pl_player/utils/pause_intent.dart';
import 'package:piliplusplus/services/service_locator.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart' show kDebugMode, debugPrint;

class AudioSessionHandler {
  AudioSessionHandler({Future<AudioSession> Function()? sessionFactory})
    : _sessionFactory = sessionFactory ?? (() => AudioSession.instance) {
    initSession();
  }

  final Future<AudioSession> Function() _sessionFactory;

  /// 初始化失败/尚未完成时为 null。旧实现是 `late`, 在 `await` 完成前调用
  /// `setActive` 会抛 `LateInitializationError`（B2-17）。
  AudioSession? _session;
  StreamSubscription<AudioInterruptionEvent>? _interruptionSub;
  StreamSubscription<void>? _noisySub;

  /// 初始化 Future 只建一次：重复调用 `initSession` 不会叠加监听，
  /// 也不需要调用方自己处理竞态。
  Future<void>? _initFuture;

  /// 中断结束要不要恢复播放（B2-02）。原来的 `_shouldResume` 布尔既没有
  /// `.unknown` 的 end 分支，也没有任何生命周期清除点。
  final _resumePolicy = InterruptionResumePolicy();

  /// 多级 duck 的音量记账（B2-13）。
  final _duckPolicy = DuckVolumePolicy();

  Future<bool> setActive(bool active) async {
    await initSession();
    final session = _session;
    if (session == null) return false;
    return session.setActive(active);
  }

  /// 可重复调用；初始化失败不抛出，只降级为「无音频会话」。
  Future<void> initSession() => _initFuture ??= _init();

  Future<void> _init() async {
    try {
      final session = await _sessionFactory();
      _session = session;
      await session.configure(const AudioSessionConfiguration.music());

      _interruptionSub = session.interruptionEventStream.listen(
        _onInterrupted,
      );

      // 耳机拔出暂停
      //
      // 这里**不能**传 `PauseSource.user`：飞行模式关蓝牙/拔耳机正是走这条
      // （`becomingNoisy`），它是系统事件而不是用户表达的「别放了」。lane F 修的
      // 真机缺陷恰恰是这条把 `userPaused` 打成 true、看门狗整段跳过计数（画面
      // 冻住 105s 无提示无恢复）。
      // 与用户按耳机线控键/通知栏暂停的区别：那个走
      // `audio_handler.AudioHandler.pause()`（已标成 `PauseSource.user`），本回调
      // 直接用 `onPause` / `pauseIfExists()`，不经过 `AudioHandler.pause()`，
      // 两条路径互不影响。
      _noisySub = session.becomingNoisyEventStream.listen((_) {
        videoPlayerServiceHandler?.onPause?.call() ??
            PlPlayerController.pauseIfExists();
      });
    } catch (err) {
      if (kDebugMode) debugPrint('audio session init failed: $err');
    }
  }

  /// 音频会话随进程存在（`setupServiceLocator` 只建一次），当前没有生产调用点；
  /// 这里补上订阅取消路径，避免「持有的监听永远不会被释放」（B2-17）。
  Future<void> dispose() async {
    await _interruptionSub?.cancel();
    await _noisySub?.cancel();
    _interruptionSub = null;
    _noisySub = null;
    _session = null;
    _resumePolicy.reset();
    _duckPolicy.reset();
    // 允许将来真有调用点（或热重启）时重新初始化，而不是变成永久哑弹。
    _initFuture = null;
  }

  /// 播放器解绑（`PlPlayerController.dispose()`）。
  ///
  /// 音频会话随进程存在（`setupServiceLocator` 只建一次），播放器却是单例、
  /// 换页即换源，所以这里是中断恢复意图唯一的事实清除点：不清的话，
  /// `begin` 之后播放器被销毁，迟到的 `end` 会拿陈旧意图去 `play()` 一个
  /// 全新的播放器。
  void onPlayerDetached() {
    _resumePolicy.reset();
    _duckPolicy.reset();
  }

  /// 中断期间用户经通知栏/锁屏/线控键要求暂停（`AudioHandler.pause()`）。
  ///
  /// 音频页的播放器不是 `PauseIntent` 的持有者，只有这里能记下它的用户意图；
  /// 视频页另由 `pauseIfExists(source: PauseSource.user)` 置 `userPaused`。
  void onUserPauseRequested() {
    _resumePolicy.onUserPause();
  }

  void _onInterrupted(AudioInterruptionEvent event) {
    final kind = switch (event.type) {
      .pause => InterruptionKind.pause,
      .duck => InterruptionKind.duck,
      .unknown => InterruptionKind.unknown,
    };
    final player = PlPlayerController.instance;
    if (event.begin) {
      switch (kind) {
        case .duck:
          if (player != null && player.playerStatus.isPlaying) {
            final volume = _duckPolicy.onBegin(player.volume.value);
            if (volume != null) {
              player.setVolume(volume, showIndicator: false);
            }
          }
        case .pause:
        case .unknown:
          final audioPlaying = videoPlayerServiceHandler?.isPlaying;
          if (audioPlaying != null) {
            if (_resumePolicy.onBegin(kind, isPlaying: audioPlaying())) {
              videoPlayerServiceHandler?.onPause?.call();
            }
          } else if (player != null) {
            if (_resumePolicy.onBegin(
              kind,
              isPlaying: player.playerStatus.isPlaying,
            )) {
              // 来电/其它 App 抢焦点：依旧 `PauseSource.system`（不是用户表达
              // 「别放了」，中断结束后 `_resumePolicy` 会恢复播放）。中断期间那个
              // 看门狗不得自动重取，靠 `PlPlayerController.canAutoRecover`（后台/
              // 二级页）与这里不置 `userPaused` 共同保证。
              player.pause(isInterrupt: true);
            }
          }
      }
    } else {
      switch (kind) {
        case .duck:
          final volume = _duckPolicy.onEnd();
          if (volume != null) {
            player?.setVolume(volume, showIndicator: false);
          }
        case .pause:
        case .unknown:
          // `.pause` 与 `.unknown` 对称处理：end 时用户已表达暂停（中断期间按了
          // 通知栏/锁屏/线控键，或视频页的 `userPaused`）就不恢复。
          final resume = _resumePolicy.onEnd(
            kind,
            userPaused: player?.userPaused ?? false,
          );
          if (resume) {
            videoPlayerServiceHandler?.onPlay?.call() ??
                PlPlayerController.instance?.play();
          }
      }
    }
  }
}
