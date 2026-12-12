import 'package:piliplusplus/plugin/pl_player/models/data_status.dart';

/// 错误占位（`lastPlayerError` 文本 + `DataStatus.error`）的落地状态。
///
/// 缺陷（vivo 实测）：直播断网 90s 触发 giveUp 后点「重试」，
/// `refetchAndPlay` 的 `RecoveryPath.reopenCurrent` 分支（直播 / 页面没注入
/// refetch 回调）只 `refreshPlayer()`，没清 `lastPlayerError` 与
/// `DataStatus.error`；而 `refetch!()` 成功分支清了。现象是播放已经恢复，
/// 「播放卡住，自动恢复已停止」占位仍浮在画面上。
class ErrorPlaceholderState {
  const ErrorPlaceholderState({
    required this.lastPlayerError,
    required this.dataStatus,
  });

  final String? lastPlayerError;
  final DataStatus dataStatus;

  /// 恢复成功（重取地址成功 / 重开当前地址成功）后的错误占位。
  ///
  /// 总是清掉错误文本；只有当前是 [DataStatus.error] 才收回
  /// [DataStatus.loaded]，loading/none 保持原样，避免把仍在重建的会话
  /// 提前标记成已加载。
  static ErrorPlaceholderState clearedAfterRecovery({
    required DataStatus dataStatus,
    required String? lastPlayerError,
  }) {
    return ErrorPlaceholderState(
      lastPlayerError: null,
      dataStatus: dataStatus == DataStatus.error
          ? DataStatus.loaded
          : dataStatus,
    );
  }
}

/// 自发恢复的滞回门：错误占位只能被「连续 [requiredHealthyTicks] 个看门狗
/// tick 位置前进」撤销。
///
/// 真机缺陷（P40 Pro，直播切飞行模式 90s `giveUp` 后恢复网络）：mpv 自己续上了
/// 播放（`positionAdvanced=true`、position 重新递增），但没有任何恢复路径去撤
/// 占位 —— 「播放卡住，自动恢复已停止」一直浮在画面上，用户只能手动点「重试」。
///
/// 反向约束：不能一看到 `position` 变化就清错误态。`position` 的单次变化可能来自
/// 一次 seek、一次事件抖动（`advanced` 只要求 `position != 上一次采样`），若据此
/// 立刻撤掉刚由 `giveUp` 置上的错误态，就会出现「错误刚置上又被抹」的另一类假绿。
/// 因此要求连续健康前进：[requiredHealthyTicks] 个 tick × 看门狗 2s = 4s
/// 位置真的在往前走，把「杂散单拍」与「真的恢复播放」区分开。
class SelfRecoveryGate {
  SelfRecoveryGate({this.requiredHealthyTicks = 2})
    : assert(requiredHealthyTicks > 0);

  /// 连续健康前进多少个 2s 采样才算恢复（默认 2 ⇒ 4s）。
  final int requiredHealthyTicks;

  int _healthyTicks = 0;

  /// 已累计的连续健康 tick 数（排障用）。
  int get healthyTicks => _healthyTicks;

  void reset() => _healthyTicks = 0;

  /// 一次看门狗采样的结论：是否达到「自发恢复」阈值（达到即返回 true，
  /// 并清零计数）。
  ///
  /// 只在 [errorActive]（当前确实挂着错误态）下的健康前进才计数：错误态之外的
  /// 前进不该预存额度，否则 `giveUp` 刚置上错误态就会被下一拍立刻撤掉。
  /// [playing] / [userPaused] / [completed] / 位置未前进同样打断连续计数。
  ///
  /// [playing] 必须为真：`position` 还有非播放来源 —— 进度条的
  /// `onSeek` 会**乐观赋值** `position.value`（`widgets/bottom_control.dart`），
  /// 错误占位是居中小卡片、底部进度条仍可交互，所以「拖两次进度条、两次落在
  /// 相邻两个 2s 采样窗」就能伪造两拍 advanced，把没回来的数据抹成已恢复。
  /// 真恢复时 mpv 在放（`playerStatus.isPlaying`），seek 停住与缓存停顿都是
  /// false，因此这条与 `positionAdvanced` 同时成立才算健康。
  bool onWatchdogTick({
    required bool errorActive,
    required bool positionAdvanced,
    required bool playing,
    required bool userPaused,
    required bool completed,
  }) {
    if (!errorActive || !positionAdvanced || !playing || userPaused || completed) {
      _healthyTicks = 0;
      return false;
    }
    _healthyTicks += 1;
    if (_healthyTicks < requiredHealthyTicks) {
      return false;
    }
    _healthyTicks = 0;
    return true;
  }
}
