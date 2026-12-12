import 'dart:io';

import 'package:piliplusplus/plugin/pl_player/utils/pause_intent.dart';
import 'package:flutter_test/flutter_test.dart';

/// B2-13：音频焦点 duck 的多级音量记账。
///
/// 原实现直接改当前音量（`* 0.5` / `* 2`）：重复 duck 永久减半，恢复也按
/// 当前值放大（用户中途调过音量就回不去）。策略抽成纯 Dart（`pause_intent.dart`），
/// `AudioSessionHandler` 只负责把结果下发给播放器，接线用源码断言钉住。
void main() {
  group('duckVolume 纯函数', () {
    test('depth 0 就是原音量（唯一恢复点）', () {
      expect(duckVolume(0.8, 0), 0.8);
      expect(duckVolume(0.8, -1), 0.8);
    });

    test('逐级衰减且单调：depth 越深越小，永远小于原音量', () {
      expect(duckVolume(0.8, 1), closeTo(0.4, 1e-9));
      expect(duckVolume(0.8, 2), closeTo(0.8 / 3, 1e-9));
      expect(duckVolume(0.8, 3), closeTo(0.8 / 4, 1e-9));
      expect(duckVolume(0.8, 2), lessThan(duckVolume(0.8, 1)));
      expect(duckVolume(0.8, 3), lessThan(duckVolume(0.8, 2)));
      for (var depth = 1; depth <= 5; depth++) {
        expect(duckVolume(0.8, depth), lessThan(0.8));
        expect(duckVolume(0.8, depth), greaterThan(0));
      }
    });
  });

  group('DuckVolumePolicy 多级 duck/恢复', () {
    test('单级：duck 减半，恢复回到原音量', () {
      final policy = DuckVolumePolicy();
      expect(policy.onBegin(0.8), closeTo(0.4, 1e-9));
      expect(policy.depth, 1);
      expect(policy.volumeBeforeDuck, 0.8);
      expect(policy.onEnd(), 0.8);
      expect(policy.depth, 0);
      expect(policy.volumeBeforeDuck, isNull);
    });

    test('多级：第二次 duck 仍以第一次的原音量为基准（不永久减半）', () {
      final policy = DuckVolumePolicy();
      final first = policy.onBegin(0.8)!;
      final second = policy.onBegin(first)!; // 传入的“当前音量”已是降过的
      expect(second, closeTo(0.8 / 3, 1e-9));
      expect(second, isNot(closeTo(first / 2, 1e-9)));
      expect(policy.volumeBeforeDuck, 0.8);
      expect(policy.depth, 2);
    });

    test('浅恢复不得提前抬起：掉一级后仍是 ducked，深到 0 才回原音量', () {
      final policy = DuckVolumePolicy();
      final first = policy.onBegin(0.8)!; // 0.4
      policy.onBegin(first); // 0.8/3
      final shallow = policy.onEnd()!;
      expect(shallow, closeTo(0.4, 1e-9));
      expect(shallow, isNot(0.8), reason: '深度未归零不能恢复原始音量');
      expect(policy.depth, 1);
      final restored = policy.onEnd()!;
      expect(restored, 0.8);
      expect(policy.depth, 0);
    });

    test('没有 begin 的 end 不下发（不会把音量放大）', () {
      final policy = DuckVolumePolicy();
      expect(policy.onEnd(), isNull);
      expect(policy.depth, 0);
    });

    test('reset（播放器解绑）丢弃深度与基准', () {
      final policy = DuckVolumePolicy()
        ..onBegin(0.8)
        ..reset();
      expect(policy.depth, 0);
      expect(policy.volumeBeforeDuck, isNull);
      expect(policy.onEnd(), isNull);
    });
  });

  group('audio_session 接线', () {
    test('duck 走策略对象，不再直接乘 0.5 / 2', () {
      final source = File('lib/services/audio_session.dart').readAsStringSync();
      expect(source, contains('_duckPolicy.onBegin('));
      expect(source, contains('_duckPolicy.onEnd()'));
      expect(source, isNot(contains('volume.value * 0.5')));
      expect(source, isNot(contains('volume.value * 2')));

      // begin 只在“真的在放”时计深度，end 与 begin 成对（同一 switch 里各一处）。
      final start = source.indexOf('void _onInterrupted');
      expect(start, isNonNegative);
      final body = source.substring(start);
      expect(RegExp(r'case \.duck:').allMatches(body).length, 2);
      expect(RegExp(r'_duckPolicy\.onBegin\(').allMatches(body).length, 1);
      expect(RegExp(r'_duckPolicy\.onEnd\(').allMatches(body).length, 1);
    });
  });
}
