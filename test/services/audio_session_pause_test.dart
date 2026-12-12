import 'dart:io';

import 'package:piliplusplus/plugin/pl_player/utils/pause_intent.dart';
import 'package:flutter_test/flutter_test.dart';

/// B2-02（二）：`.unknown` 的 begin/end 对称 + 生命周期清除点。
///
/// `AudioSessionHandler` 需要平台通道，单测起不来；策略本体（纯 Dart）直接跑，
/// 接线用源码断言钉住（与 `pause_entry_source_test.dart` 同一手法）：真机上
/// 「begin 处理了 .unknown、end 漏了」这种单边不对称只能靠这里拦住。
void main() {
  group('InterruptionResumePolicy', () {
    test('.unknown 与 .pause 的 begin 结果一致', () {
      final pauseBegin = InterruptionResumePolicy()
          .onBegin(InterruptionKind.pause, isPlaying: true);
      final unknownBegin = InterruptionResumePolicy()
          .onBegin(InterruptionKind.unknown, isPlaying: true);
      expect(unknownBegin, pauseBegin);
      expect(unknownBegin, isTrue);
    });

    test('.unknown 的 end 也恢复（不再单边丢弃）', () {
      final policy = InterruptionResumePolicy()
        ..onBegin(InterruptionKind.unknown, isPlaying: true);
      expect(policy.onEnd(InterruptionKind.unknown, userPaused: false), isTrue);
      expect(policy.resumeWanted, isFalse);
      expect(policy.interrupted, isFalse);
    });

    test('未 begin 就来的 end 不恢复（不残留上一次的意图）', () {
      final policy = InterruptionResumePolicy()
        ..onBegin(InterruptionKind.pause, isPlaying: true)
        ..reset(); // 播放器解绑
      expect(policy.onEnd(InterruptionKind.unknown, userPaused: false), isFalse);
    });

    test('reset（播放器解绑/会话释放）后 intent 与 interrupted 都归零', () {
      final policy = InterruptionResumePolicy()
        ..onBegin(InterruptionKind.pause, isPlaying: true);
      expect(policy.resumeWanted, isTrue);

      policy.reset();
      expect(policy.resumeWanted, isFalse);
      expect(policy.interrupted, isFalse);
      expect(policy.onEnd(InterruptionKind.pause, userPaused: false), isFalse);
    });

    test('onUserPause 只在中断中撤销意图，不在中断中无副作用', () {
      final policy = InterruptionResumePolicy()..onUserPause();
      expect(policy.onBegin(InterruptionKind.pause, isPlaying: true), isTrue,
          reason: '中断外的用户暂停不该让之后的中断无法恢复');
    });
  });

  group('audio_session 接线', () {
    String interruptionBody() {
      final source = File('lib/services/audio_session.dart').readAsStringSync();
      final start = source.indexOf('void _onInterrupted');
      expect(start, isNonNegative, reason: 'audio_session.dart 里找不到 _onInterrupted');
      return source.substring(start);
    }

    test('begin / end 都对 .pause 与 .unknown 成对处理', () {
      final body = interruptionBody();
      expect(
        RegExp(r'case \.pause:').allMatches(body).length,
        2,
        reason: 'begin 与 end 各一处；少一处就是单边丢弃',
      );
      expect(RegExp(r'case \.unknown:').allMatches(body).length, 2);
      expect(body, contains('_resumePolicy.onBegin('));
      expect(body, contains('_resumePolicy.onEnd('));
    });

    test('end 恢复前查用户意图（视频页 userPaused / 通知栏暂停）', () {
      final body = interruptionBody();
      expect(body, contains('userPaused: player?.userPaused ?? false'));

      // 通知栏/锁屏/线控键的暂停经 `AudioHandler.pause()` 记账（音频页没有
      // `PauseIntent`，只能走这条边沿撤销恢复意图）。
      final handler = File('lib/services/audio_handler.dart').readAsStringSync();
      final start = handler.indexOf('Future<void> pause() {');
      final end = handler.indexOf('CommonIntroController? _findIntroController', start);
      expect(start, isNonNegative);
      expect(end, greaterThan(start));
      expect(
        handler.substring(start, end),
        contains('audioSessionHandler?.onUserPauseRequested()'),
      );
    });

    test('播放器销毁时清空恢复意图（生命周期清除点）', () {
      final source = File('lib/services/audio_session.dart').readAsStringSync();
      expect(source, contains('void onPlayerDetached()'));
      expect(source, contains('_resumePolicy.reset()'));

      final controller = File(
        'lib/plugin/pl_player/controller.dart',
      ).readAsStringSync();
      final start = controller.indexOf('  void dispose() {');
      final end = controller.indexOf('static void updatePlayCount()', start);
      expect(start, isNonNegative);
      expect(end, greaterThan(start));
      expect(
        controller.substring(start, end),
        contains('audioSessionHandler?.onPlayerDetached()'),
        reason: 'dispose 是唯一的播放器解绑点，不清就会拿陈旧意图给新播放器起播',
      );
    });
  });
}
