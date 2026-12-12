import 'package:piliplusplus/plugin/pl_player/utils/pause_intent.dart';
import 'package:flutter_test/flutter_test.dart';

/// B2-02（一）：音频焦点中断的恢复判定。
///
/// 真机上「来电→暂停→通话结束→恢复」的判定全在 [InterruptionResumePolicy]
/// 里（`lib/services/audio_session.dart` 只负责把事件喂进来、把动作落到真实
/// 播放器/音频页上），所以这里注入事件序列就能离线断言「恢复/不恢复」。
///
/// 修前的实现（`_shouldResume` 布尔）：begin 把 `.pause`/`.unknown` 合并、
/// end 对 `.unknown` 空语句、无清除点、不看用户意图 —— 下面每组都会红。
class _FakePlayer {
  _FakePlayer({this.playing = true});

  /// mpv 是否在放（缓冲期也会是 false，与 `playerStatus.isPlaying` 同义）。
  bool playing;
  final intent = PauseIntent();

  /// 中断 begin 的落点：`player.pause(isInterrupt: true)`，系统来源。
  void pauseFromInterruption() {
    playing = false;
    intent.onPause(PauseSource.system);
  }

  /// 用户经通知栏/锁屏/线控键暂停（视频页走 `pauseIfExists(source: user)`）。
  void userPause() {
    playing = false;
    intent.onPause(PauseSource.user);
  }

  void play() {
    playing = true;
    intent.onPlay();
  }
}

/// 与 `AudioSessionHandler._onInterrupted` 同形的驱动：begin → 暂停（仅当在
/// 放）、end → 恢复（仅当策略允许）。真机接线不可实例化（音频会话要平台
/// 通道），这里用假播放器跑同一条判定。
class _InterruptionDriver {
  _InterruptionDriver(this.player);

  final _FakePlayer player;
  final policy = InterruptionResumePolicy();
  int playCalls = 0;

  void begin(InterruptionKind kind) {
    if (policy.onBegin(kind, isPlaying: player.playing)) {
      player.pauseFromInterruption();
    }
  }

  /// `audio_handler.AudioHandler.pause()` 的记账边沿。
  void onUserPauseRequested() {
    policy.onUserPause();
  }

  void end(InterruptionKind kind) {
    if (policy.onEnd(kind, userPaused: player.intent.userPaused)) {
      playCalls++;
      player.play();
    }
  }
}

void main() {
  group('中断事件序列', () {
    test('来电→暂停→结束：恢复一次播放，意图消费即清零', () {
      final player = _FakePlayer();
      final driver = _InterruptionDriver(player)..begin(InterruptionKind.pause);

      expect(player.playing, isFalse, reason: '中断开始必须真的暂停');
      expect(driver.policy.resumeWanted, isTrue);

      driver.end(InterruptionKind.pause);
      expect(driver.playCalls, 1);
      expect(player.playing, isTrue);
      expect(driver.policy.resumeWanted, isFalse);
      expect(driver.policy.interrupted, isFalse);

      // 迟到的 end 不得拿陈旧意图再起播一次
      driver.end(InterruptionKind.pause);
      expect(driver.playCalls, 1);
      expect(player.playing, isTrue);
    });

    test('`.unknown` 中断：begin 暂停、end 恢复（与 `.pause` 对称）', () {
      final player = _FakePlayer();
      final driver = _InterruptionDriver(player)
        ..begin(InterruptionKind.unknown);

      expect(player.playing, isFalse);
      expect(driver.policy.resumeWanted, isTrue);

      driver.end(InterruptionKind.unknown);
      expect(driver.playCalls, 1);
      expect(driver.policy.resumeWanted, isFalse,
          reason: '恢复意图必须消费即清零，否则下一个 end 会把新播放器拉起来');
    });

    test('中断期间用户按通知栏暂停（音频页路径）→ 结束时不起来', () {
      final player = _FakePlayer();
      final driver = _InterruptionDriver(player)
        ..begin(InterruptionKind.pause)
        ..onUserPauseRequested(); // AudioHandler.pause()

      expect(driver.policy.resumeWanted, isFalse);

      driver.end(InterruptionKind.pause);
      expect(driver.playCalls, 0);
      expect(player.playing, isFalse, reason: '用户已明确要求别放了');
    });

    test('中断期间用户按暂停（视频页 userPaused）→ 结束时不起来', () {
      final player = _FakePlayer();
      final driver = _InterruptionDriver(player)..begin(InterruptionKind.pause);

      player.userPause(); // pauseIfExists(source: PauseSource.user)
      expect(player.intent.userPaused, isTrue);

      driver.end(InterruptionKind.pause);
      expect(driver.playCalls, 0);
      expect(player.playing, isFalse);
      expect(driver.policy.resumeWanted, isFalse);
    });

    test('中断开始时没在放（缓冲/已暂停）→ 既不停也不恢复', () {
      final player = _FakePlayer(playing: false);
      final driver = _InterruptionDriver(player)..begin(InterruptionKind.pause);

      expect(driver.policy.resumeWanted, isFalse);
      driver.end(InterruptionKind.pause);
      expect(driver.playCalls, 0);
      expect(player.playing, isFalse);
    });

    test('播放器解绑后再来 end：不得起播新播放器', () {
      final player = _FakePlayer();
      final driver = _InterruptionDriver(player)..begin(InterruptionKind.pause);
      expect(driver.policy.resumeWanted, isTrue);

      driver.policy.reset(); // PlPlayerController.dispose → onPlayerDetached
      driver.end(InterruptionKind.pause);
      expect(driver.playCalls, 0);
      expect(player.playing, isFalse);
    });

    test('duck（降音量）不参与恢复状态', () {
      final player = _FakePlayer();
      final driver = _InterruptionDriver(player)..begin(InterruptionKind.duck);

      expect(driver.policy.interrupted, isFalse);
      expect(driver.policy.resumeWanted, isFalse);
      expect(player.playing, isTrue, reason: 'duck 只降音量，不暂停');

      driver.end(InterruptionKind.duck);
      expect(driver.playCalls, 0);
    });
  });
}
