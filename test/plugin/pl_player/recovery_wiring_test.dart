import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 控制器侧接线断言（REVIEW-FS 问题清单第 7 条：纯函数全绿、接线无人守）。
///
/// `PlPlayerController` 需要 libmpv，纯逻辑都抽成了
/// [RecoveryPresence] / [SelfRecoveryGate] / [RecoveryBudget] 并各有单测；剩下
/// 「纯函数有没有被喂对参数」只能用源码断言钉住（与 `live_source_flag_test.dart`
/// 同一手法）：
/// - 人不在场（切后台 / 压栈二级页 / 来电）时看门狗不计数、两条恢复路径不在背后
///   起播（REVIEW-FS §2 a A2/A3/A4）；
/// - 自发恢复的门带 `playing`（§2 b，防「连拖两次进度条」假绿）；
/// - 自发恢复后解除 `gaveUp`（§2 c）。
void main() {
  final source = File(
    'lib/plugin/pl_player/controller.dart',
  ).readAsStringSync();

  String slice(String from, {String? to}) {
    final start = source.indexOf(from);
    expect(start, isNonNegative, reason: 'controller.dart 里找不到 `$from`');
    if (to == null) return source.substring(start);
    final end = source.indexOf(to, start + from.length);
    expect(end, greaterThan(start), reason: '`$from` 之后找不到 `$to`');
    return source.substring(start, end);
  }

  test('看门狗采样带 userPresent: canAutoRecover', () {
    final sample = slice('_watchdog.tick(', to: '(tick.kind)');
    expect(sample, contains('userPresent: canAutoRecover'));
  });

  test('_resumeAfterRecovery 在人不在场时直接返回，不在背后 play()', () {
    final resume = slice(
      'Future<void> _resumeAfterRecovery()',
      to: 'await play(hideControls: false)',
    );
    expect(resume, contains('if (!canAutoRecover)'));
  });

  test('恢复动作的重开（_openDataSource）不给人不在场时的自动起播', () {
    final open = slice('final autoplayNow =', to: '_pauseIntent.onPlay()');
    expect(open, contains('autoplay && (!_refetching || canAutoRecover)'));
  });

  test('自发恢复的门带 playing: playerStatus.isPlaying', () {
    final gate = slice(
      '_selfRecovery.onWatchdogTick(',
      to: '_clearRecoveryError()',
    );
    expect(gate, contains('playing: playerStatus.isPlaying'));
  });

  test('自愈成功后解除 gaveUp（_recovery.onSelfRecovered）', () {
    final branch = slice(
      '_selfRecovery.onWatchdogTick(',
      to: 'switch (action)',
    );
    expect(branch, contains('_recovery.onSelfRecovered()'));
  });

  test('canAutoRecover 由前台 + 路由栈顶 + PiP + 后台播放设置组成', () {
    final getter = slice(
      'bool get canAutoRecover',
      to: 'DeviceOrientation? _orientation',
    );
    expect(getter, contains('isCurrVideoPage: _isCurrVideoPage'));
    expect(getter, contains('visible: _windowInForeground'));
    expect(getter, contains('inPipWindow:'));
    expect(getter, contains('keepPlayInBackground: continuePlayInBackground'));

    // 桌面窗口失焦（`.inactive`）不算「人不在场」，否则桌面失焦后不再自愈。
    final foreground = slice(
      'bool get _windowInForeground',
      to: 'bool get canAutoRecover',
    );
    expect(foreground, contains('!PlatformUtils.isMobile'));
  });
}
