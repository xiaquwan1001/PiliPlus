import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/services/service_locator.dart';
import 'package:audio_session/audio_session.dart';

class AudioSessionHandler {
  late AudioSession _session;
  bool _shouldResume = false;

  Future<bool> setActive(bool active) {
    return _session.setActive(active);
  }

  AudioSessionHandler() {
    initSession();
  }

  Future<void> initSession() async {
    _session = await AudioSession.instance;
    _session.configure(const AudioSessionConfiguration.music());

    _session.interruptionEventStream.listen(_onInterrupted);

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
    _session.becomingNoisyEventStream.listen((_) {
      videoPlayerServiceHandler?.onPause?.call() ??
          PlPlayerController.pauseIfExists();
    });
  }

  void _onInterrupted(AudioInterruptionEvent event) {
    if (event.begin) {
      final player = PlPlayerController.instance;
      switch (event.type) {
        case .duck:
          if (player != null && player.playerStatus.isPlaying) {
            player.setVolume(player.volume.value * 0.5, showIndicator: false);
          }
        case .pause:
        case .unknown:
          final isAudioPlaying = videoPlayerServiceHandler?.isPlaying;
          if (isAudioPlaying != null) {
            if (isAudioPlaying()) {
              _shouldResume = true;
              videoPlayerServiceHandler?.onPause?.call();
            }
          } else if (player != null && player.playerStatus.isPlaying) {
            _shouldResume = true;
            // 来电/其它 App 抢焦点：依旧 `PauseSource.system`（不是用户表达
            // 「别放了」，中断结束后 `_shouldResume` 会恢复播放）。中断期间那个
            // 看门狗不得自动重取，靠 `PlPlayerController.canAutoRecover`（后台/
            // 二级页）与这里不置 `userPaused` 共同保证。
            player.pause(isInterrupt: true);
          }
      }
    } else {
      switch (event.type) {
        case .duck:
          final player = PlPlayerController.instance;
          player?.setVolume(player.volume.value * 2, showIndicator: false);
        case .pause:
          if (_shouldResume) {
            _shouldResume = false;
            videoPlayerServiceHandler?.onPlay?.call() ??
                PlPlayerController.instance?.play();
          }
        case .unknown:
      }
    }
  }
}
