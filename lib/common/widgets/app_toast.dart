import 'dart:async';

import 'package:flutter/foundation.dart'
    show debugPrint, kDebugMode, visibleForTesting;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';

/// 启动早期唯一安全的 toast 出口。
///
/// `SmartDialog` 的 `DialogProxy.contextToast` 是 `late` 字段，由
/// `FlutterSmartDialog.init` 在**首帧 build** 时赋值；在那之前调用
/// `SmartDialog.showToast` 会抛 `LateInitializationError: Field 'contextToast'
/// has not been initialized`，提示丢失且异常无人接管（elden 冒烟
/// `pp5923.log`：启动早期请求失败的 toast 就这么没了）。
///
/// 这里把「未就绪」当成**可重试状态**：只认 `LateInitializationError` 这一类
/// 错误，等下一帧再投递；其它错误原样上抛，不做裸 `catch`。
abstract final class AppToast {
  /// 两次投递尝试之间的间隔（首帧通常几毫秒内就到，32ms 足够，又不至于空转）。
  static const _retryInterval = Duration(milliseconds: 32);

  /// 重试上限（≈4.8s）。真机启动到首帧远超这个量级就说明窗口根本没建起来，
  /// 此时继续排队只会留下永不触发的 Timer，记一条日志即可。
  static const _maxAttempts = 150;

  /// 可注入的投递实现，默认走 `SmartDialog.showToast`。
  ///
  /// 测试用它计数/模拟「未就绪」，与 `LoadingState.dismissLoadingMask` 同一套
  /// 可替换静态成员的做法，避免为了测一条守卫去搭完整 Overlay。
  @visibleForTesting
  static Future<void> Function(String message) showToast = _showWithSmartDialog;

  static Future<void> _showWithSmartDialog(String message) =>
      SmartDialog.showToast(message);

  /// 投递 [message]，`SmartDialog` 未就绪时延后重试，就绪后只投递一次。
  static Future<void> showWhenReady(String message) async {
    for (var attempt = 1; ; attempt++) {
      try {
        await showToast(message);
        return;
      } on Error catch (error, stackTrace) {
        if (!_isNotReady(error)) {
          Error.throwWithStackTrace(error, stackTrace);
        }
        if (attempt >= _maxAttempts) {
          if (kDebugMode) {
            debugPrint('🌹🌹AppToast: SmartDialog 始终未就绪，丢弃提示 $message');
          }
          return;
        }
        if (kDebugMode) {
          debugPrint(
            '🌹🌹AppToast: SmartDialog 未就绪，${_retryInterval.inMilliseconds}ms 后重试（第 $attempt 次）',
          );
        }
        // 未就绪时 `showToast` 已经把这枚 toast 塞进内部队列才抛错（`_show` 先
        // `shown = true` 再读 `contextToast`），不清掉的话下一次投递会被当成
        // 「队列里已有一条」而永远排不上。此刻还没有任何 toast 真的显示过，
        // 清队列不会误伤可见提示。
        await SmartDialog.dismiss(status: SmartStatus.allToast);
      }
      await Future<void>.delayed(_retryInterval);
    }
  }

  /// `late` 字段未初始化时抛的 `LateInitializationError`（`dart:_internal` 的
  /// `LateError`，没有公开类型可用，只能按 `toString()` 前缀识别）。
  static bool _isNotReady(Object error) =>
      error is Error && error.toString().startsWith('LateInitializationError');
}
