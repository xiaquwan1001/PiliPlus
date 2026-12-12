import 'package:piliplusplus/plugin/pl_player/utils/pause_intent.dart';
import 'package:flutter_test/flutter_test.dart';

/// `userPaused` 假阳性（vivo 日志 17:16:48）：切飞行模式时
/// `playing=false` 且 `userPaused=true` —— 系统/音频焦点/内部重开引起的
/// 暂停被当成用户暂停，看门狗整段跳过计数。只有用户 UI 入口
/// （播放/暂停按钮、双击画面、控制条）才能置 `userPaused`。
void main() {
  group('PauseIntent', () {
    test('系统暂停不置 userPaused', () {
      final intent = PauseIntent();
      intent.onPause(PauseSource.system);
      expect(intent.userPaused, isFalse);
    });

    test('用户暂停置位，play 清除', () {
      final intent = PauseIntent();
      intent.onPause(PauseSource.user);
      expect(intent.userPaused, isTrue);
      intent.onPlay();
      expect(intent.userPaused, isFalse);
    });

    test('用户暂停后系统再暂停，仍是用户暂停', () {
      final intent = PauseIntent()
        ..onPause(PauseSource.user)
        ..onPause(PauseSource.system);
      expect(intent.userPaused, isTrue);
    });

    test('系统暂停后再用户暂停才置位', () {
      final intent = PauseIntent()..onPause(PauseSource.system);
      expect(intent.userPaused, isFalse);
      intent.onPause(PauseSource.user);
      expect(intent.userPaused, isTrue);
    });
  });

  group('缓冲态（mpv paused-for-cache ⇒ playerStatus == .paused）', () {
    // 缓冲期 mpv 发 `stream.playing=false` ⇒ `playerStatus == .paused`。暂停
    // 判据不能看它此刻在不在放：拔耳机/通知暂停若在 `isPlaying` 上早退，
    // `pause()` 不执行、`PauseSource.user` 不记账，缓冲填满后自动续播。
    test('有播放器实例就必须下发暂停', () {
      expect(shouldHaltExistingPlayer(hasPlayer: true), isTrue);
    });

    test('无实例时维持旧契约：不下发', () {
      expect(shouldHaltExistingPlayer(hasPlayer: false), isFalse);
    });

    test('缓冲期的用户暂停也必须落下 userPaused', () {
      final intent = PauseIntent();
      if (shouldHaltExistingPlayer(hasPlayer: true)) {
        intent.onPause(PauseSource.user);
      }
      expect(intent.userPaused, isTrue);
    });

    test('缓冲期的系统暂停（拔耳机）也要落地，但不能变成用户暂停', () {
      final intent = PauseIntent();
      if (shouldHaltExistingPlayer(hasPlayer: true)) {
        intent.onPause(PauseSource.system);
      }
      expect(intent.userPaused, isFalse,
          reason: '拔耳机是系统事件；置 userPaused 会让看门狗整段跳过计数，画面冻住不再恢复');
    });
  });
}
