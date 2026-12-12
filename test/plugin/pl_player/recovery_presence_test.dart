import 'package:piliplusplus/plugin/pl_player/utils/recovery_presence.dart';
import 'package:flutter_test/flutter_test.dart';

/// `RecoveryPresence.canAutoRecover` 的判定（REVIEW-FS §2 a 的结构性兜底）。
///
/// 控制器侧接线：`PlPlayerController.canAutoRecover` 把 `visible`（生命周期）、
/// `_isCurrVideoPage`（路由栈顶）、PiP、`continuePlayInBackground` 喂进来，
/// 三处消费它 —— 看门狗采样 `userPresent`（不计数/不自动恢复）、
/// `_resumeAfterRecovery()`（不在背后 `play()`）、`_openDataSource`（恢复动作
/// 的重开不自动起播）。
void main() {
  group('RecoveryPresence 自动恢复是否允许', () {
    test('前台 + 视频页 → 允许（防回归：正常观看必须还能自动恢复）', () {
      expect(
        RecoveryPresence.canAutoRecover(
          isCurrVideoPage: true,
          visible: true,
          inPipWindow: false,
          keepPlayInBackground: false,
        ),
        isTrue,
      );
    });

    test('切后台（默认 continuePlayInBackground=false）→ 不允许', () {
      expect(
        RecoveryPresence.canAutoRecover(
          isCurrVideoPage: true,
          visible: false,
          inPipWindow: false,
          keepPlayInBackground: false,
        ),
        isFalse,
        reason: '后台 30s 自动重取会把播放拉起来，声音在口袋里响',
      );
    });

    test('压栈二级页（路由栈顶不是视频页）→ 不允许，即便窗口还在前台', () {
      expect(
        RecoveryPresence.canAutoRecover(
          isCurrVideoPage: false,
          visible: true,
          inPipWindow: false,
          keepPlayInBackground: false,
        ),
        isFalse,
        reason: 'didPushNext 已把播放器 pause()，二级页背后不得自动恢复播放',
      );
    });

    test('来电/抢焦点通常同时压后台 → 不允许', () {
      expect(
        RecoveryPresence.canAutoRecover(
          isCurrVideoPage: true,
          visible: false,
          inPipWindow: false,
          keepPlayInBackground: false,
        ),
        isFalse,
      );
    });

    test('PiP 小窗（窗口已不在前台但人在看）→ 允许', () {
      expect(
        RecoveryPresence.canAutoRecover(
          isCurrVideoPage: true,
          visible: false,
          inPipWindow: true,
          keepPlayInBackground: false,
        ),
        isTrue,
        reason: 'PiP 里卡死必须照样自愈，否则用户只能手动点重试',
      );
    });

    test('用户开了后台播放 → 允许（后台继续播放正是他要的）', () {
      expect(
        RecoveryPresence.canAutoRecover(
          isCurrVideoPage: true,
          visible: false,
          inPipWindow: false,
          keepPlayInBackground: true,
        ),
        isTrue,
      );
    });

    test('二级页 + 后台播放设置 → 仍不允许（二级页是页面主动暂停）', () {
      expect(
        RecoveryPresence.canAutoRecover(
          isCurrVideoPage: false,
          visible: true,
          inPipWindow: true,
          keepPlayInBackground: true,
        ),
        isFalse,
      );
    });
  });
}
