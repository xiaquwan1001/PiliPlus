import 'package:piliplusplus/plugin/pl_player/models/data_status.dart';
import 'package:piliplusplus/plugin/pl_player/utils/error_placeholder.dart';
import 'package:flutter_test/flutter_test.dart';

/// 恢复成功后的错误占位（vivo 实测缺陷）：
/// 直播断网 90s giveUp 后点「重试」走 `RecoveryPath.reopenCurrent` 分支，
/// 旧实现只重开没清 `lastPlayerError`/`DataStatus.error`，播放恢复了但
/// 「播放卡住，自动恢复已停止」仍浮在画面上。两条恢复路径统一落到
/// [ErrorPlaceholderState.clearedAfterRecovery]。
void main() {
  group('ErrorPlaceholderState.clearedAfterRecovery', () {
    test('error + 有错误文本 → 占位消失（loaded，无错误文本）', () {
      final state = ErrorPlaceholderState.clearedAfterRecovery(
        dataStatus: DataStatus.error,
        lastPlayerError: '播放卡住，自动恢复已停止',
      );
      expect(state.dataStatus, DataStatus.loaded);
      expect(state.lastPlayerError, isNull);
    });

    test('loading / none / loaded 不被提前标成 loaded', () {
      for (final current in [
        DataStatus.loading,
        DataStatus.none,
        DataStatus.loaded,
      ]) {
        final state = ErrorPlaceholderState.clearedAfterRecovery(
          dataStatus: current,
          lastPlayerError: null,
        );
        expect(state.dataStatus, current, reason: '$current 应保持原状态');
        expect(state.lastPlayerError, isNull);
      }
    });
  });
}
