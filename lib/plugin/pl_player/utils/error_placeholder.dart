import 'package:PiliPlus/plugin/pl_player/models/data_status.dart';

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
