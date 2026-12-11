import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 暂停入口的「用户意图」归属（REVIEW-FS §2 a A1）。
///
/// `pause(source:)` 的默认值是 `PauseSource.system`，而 `userPaused` 只由显式
/// `PauseSource.user` 置位 ⇒ **漏传就退化**（用户暂停被看门狗当卡住、30s 自动
/// 恢复播放）。`audio_handler` / `audio_session` 都需要平台通道与 audio_service，
/// 单测起不来，所以这两条最容易改错的接线用源码断言钉住（与
/// `live_source_flag_test.dart` 同一手法）。
void main() {
  String slice(String path, String from, {String? to}) {
    final source = File(path).readAsStringSync();
    final start = source.indexOf(from);
    expect(start, isNonNegative, reason: '$path 里找不到 `$from`');
    if (to == null) return source.substring(start);
    final end = source.indexOf(to, start + from.length);
    expect(end, greaterThan(start), reason: '$path 里 `$from` 之后找不到 `$to`');
    return source.substring(start, end);
  }

  test('媒体通知 / 锁屏 / 耳机线控键暂停 → PauseSource.user', () {
    final pause = slice(
      'lib/services/audio_handler.dart',
      'Future<void> pause()',
      to: 'CommonIntroController? _findIntroController',
    );
    expect(
      pause,
      contains('PlPlayerController.pauseIfExists(source: PauseSource.user)'),
      reason: '通知栏/锁屏/线控键是用户动作，必须记成用户暂停',
    );
  });

  test('耳机拔出（becomingNoisy）→ 仍是 PauseSource.system', () {
    // 飞行模式关蓝牙走这条；改成 user 会复现 lane F 要修的真机缺陷
    // （userPaused=true ⇒ 看门狗整段跳过计数 ⇒ 冻住 105s 无提示）。
    final noisy = slice(
      'lib/services/audio_session.dart',
      'becomingNoisyEventStream.listen',
      to: 'void onPlayerDetached',
    );
    expect(noisy, contains('PlPlayerController.pauseIfExists('));
    expect(
      noisy,
      isNot(contains('PauseSource.user')),
      reason: '耳机拔出是系统事件，它与线控键按键不是同一个入口',
    );
  });

  test('音频焦点中断（来电/抢焦点）→ 仍是 PauseSource.system', () {
    // 中断期间的「不许自动恢复」由 canAutoRecover（后台/二级页）兜，
    // 不靠把中断伪造成用户暂停（那会让中断结束后 `_shouldResume` 失效时永久静默）。
    final interrupted = slice(
      'lib/services/audio_session.dart',
      'void _onInterrupted',
    );
    expect(interrupted, contains('pause(isInterrupt: true)'));
    expect(interrupted, isNot(contains('PauseSource.user')));
  });

  // B2-01：接线正确但被 `isPlaying` 前置挡住 —— 缓冲期（playerStatus 已
  // 是 .paused）拔耳机/通知暂停完全不生效，暂停意图也记不下来。
  test('pauseIfExists 不再以 isPlaying 为前置（缓冲期暂停必须落地）', () {
    final body = slice(
      'lib/plugin/pl_player/controller.dart',
      'static Future<void>? pauseIfExists',
      to: 'static Future<void>? seekToIfExists',
    );
    expect(body, contains('shouldHaltExistingPlayer(hasPlayer:'));
    expect(
      body,
      isNot(contains('playerStatus.isPlaying')),
      reason: '缓冲期 playerStatus 已是 .paused；以 isPlaying 为前置会让暂停在早退里丢掉',
    );
    expect(body, contains('return null;'), reason: '无实例时仍返回 null');
  });

  test('pause() 先记账用户意图再 await 播放器', () {
    // await 期间 mpv 抛错/拖住也不能丢用户意图（否则缓冲填满后自动续播）。
    final body = slice(
      'lib/plugin/pl_player/controller.dart',
      'Future<void> pause({',
      to: 'bool tripling',
    );
    final intentAt = body.indexOf('_pauseIntent.onPause(source)');
    // Batch5 P2-2a：播放器暂停改走可注入的 pausePlayer（生产环境仍等价于
    // `_videoPlayerController?.pause`），顺序断言只看「记账早于 await」本身；
    // 缓冲期暂停的行为由 pause_wiring_test.dart 直接驱动，不再依赖表达式形状。
    final awaitAt = body.indexOf('await pausePlayer()');
    expect(intentAt, isNonNegative, reason: 'pause() 里找不到意图记账');
    expect(awaitAt, isNonNegative, reason: 'pause() 里找不到播放器暂停');
    expect(intentAt, lessThan(awaitAt));
    // 注入钩子的生产 fallback 必须仍是真实播放器暂停（REVIEW-B5 §5-4）。
    expect(
      body,
      contains('debugPausePlayer ?? _videoPlayerController?.pause'),
      reason: '生产 fallback 被改成 null 就等于永远不暂停播放器',
    );
  });
}
