import 'package:PiliPlus/plugin/pl_player/utils/pause_intent.dart';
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
}
