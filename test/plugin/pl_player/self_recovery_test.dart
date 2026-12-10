import 'package:PiliPlus/plugin/pl_player/models/data_status.dart';
import 'package:PiliPlus/plugin/pl_player/utils/error_placeholder.dart';
import 'package:PiliPlus/plugin/pl_player/utils/watchdog.dart';
import 'package:flutter_test/flutter_test.dart';

/// 自发恢复（P40 Pro 真机缺陷）：直播断网 90s `giveUp` 置错误占位后恢复网络，
/// mpv 自己续上了播放（`positionAdvanced=true`），但没有任何路径去撤占位。
///
/// 控制器侧接线在 `_tickWatchdog` 里：每拍把 `dataStatus.error` +
/// `positionAdvanced` + `userPaused` + `completed` 喂给 [SelfRecoveryGate]，
/// 达到阈值就调 `_clearRecoveryError()`（=[ErrorPlaceholderState.clearedAfterRecovery]）。
/// 这里钉住纯逻辑部分：阈值、滞回、以及「手动重试不受滞回影响」的回归。
void main() {
  group('SelfRecoveryGate 自发恢复', () {
    test('错误态下连续 2 拍位置前进 → 撤销错误占位', () {
      final gate = SelfRecoveryGate();
      // 滞回参数：2 拍 × 看门狗 2s 采样 = 4s 连续前进。
      expect(gate.requiredHealthyTicks * WatchdogTracker.tickSeconds, 4);

      expect(
        gate.onWatchdogTick(
          errorActive: true,
          positionAdvanced: true,
          userPaused: false,
          completed: false,
        ),
        isFalse,
        reason: '第 1 拍还不够，错误占位必须还在',
      );
      expect(
        gate.onWatchdogTick(
          errorActive: true,
          positionAdvanced: true,
          userPaused: false,
          completed: false,
        ),
        isTrue,
        reason: '第 2 拍连续前进才算恢复',
      );

      final cleared = ErrorPlaceholderState.clearedAfterRecovery(
        dataStatus: DataStatus.error,
        lastPlayerError: '播放卡住，自动恢复已停止',
      );
      expect(cleared.dataStatus, DataStatus.loaded);
      expect(cleared.lastPlayerError, isNull);
    });

    test('单拍前进 / 前进-卡住-前进 都不撤销（滞回生效）', () {
      final gate = SelfRecoveryGate();

      // 单次杂散 position 变化（seek、事件抖动）：一拍就断，不抹错误态。
      expect(
        gate.onWatchdogTick(
          errorActive: true,
          positionAdvanced: true,
          userPaused: false,
          completed: false,
        ),
        isFalse,
      );
      expect(gate.healthyTicks, 1);

      // 中间夹一拍没前进：连续计数被打断，从头再来。
      expect(
        gate.onWatchdogTick(
          errorActive: true,
          positionAdvanced: false,
          userPaused: false,
          completed: false,
        ),
        isFalse,
      );
      expect(gate.healthyTicks, 0);
      expect(
        gate.onWatchdogTick(
          errorActive: true,
          positionAdvanced: true,
          userPaused: false,
          completed: false,
        ),
        isFalse,
        reason: '断了之后又只前进一拍，仍不算恢复',
      );
    });

    test('错误态之外的前进不预存额度（giveUp 后第一拍不能立刻抹掉）', () {
      final gate = SelfRecoveryGate();
      // 错误态置上之前已有过的健康前进。
      expect(
        gate.onWatchdogTick(
          errorActive: false,
          positionAdvanced: true,
          userPaused: false,
          completed: false,
        ),
        isFalse,
      );
      expect(gate.healthyTicks, 0);
      // giveUp 置错误态 → 后续第一拍前进仍不足以清。
      expect(
        gate.onWatchdogTick(
          errorActive: true,
          positionAdvanced: true,
          userPaused: false,
          completed: false,
        ),
        isFalse,
      );
    });

    test('用户暂停 / 播放结束期间的位置变化不算恢复', () {
      for (final blocked in [
        (userPaused: true, completed: false),
        (userPaused: false, completed: true),
      ]) {
        final gate = SelfRecoveryGate();
        for (var i = 0; i < 4; i++) {
          expect(
            gate.onWatchdogTick(
              errorActive: true,
              positionAdvanced: true,
              userPaused: blocked.userPaused,
              completed: blocked.completed,
            ),
            isFalse,
            reason: '$blocked',
          );
        }
        expect(gate.healthyTicks, 0);
      }
    });

    test('回归：giveUp 后点「重试」（manual 路径）立即清，不等滞回', () {
      final gate = SelfRecoveryGate();
      // 错误态下已经积累了一拍前进（尚未达阈值），此时用户点重试。
      expect(
        gate.onWatchdogTick(
          errorActive: true,
          positionAdvanced: true,
          userPaused: false,
          completed: false,
        ),
        isFalse,
      );
      expect(gate.healthyTicks, 1);

      // `refetchAndPlay(manual: true)` 成功后直接走 `_clearRecoveryError()`
      // （直播走 reopenCurrent 分支），与看门狗拍数无关。
      final cleared = ErrorPlaceholderState.clearedAfterRecovery(
        dataStatus: DataStatus.error,
        lastPlayerError: '播放卡住，自动恢复已停止',
      );
      expect(cleared.dataStatus, DataStatus.loaded);
      expect(cleared.lastPlayerError, isNull);

      // 清完之后后续健康前进不再重复触发恢复动作。
      expect(
        gate.onWatchdogTick(
          errorActive: false,
          positionAdvanced: true,
          userPaused: false,
          completed: false,
        ),
        isFalse,
      );
      expect(gate.healthyTicks, 0);
    });
  });
}
