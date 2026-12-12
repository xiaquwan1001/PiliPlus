import 'package:piliplusplus/utils/storage_pref.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show Offset, Size;
import 'package:nativeapi/nativeapi.dart' as nativeapi;
import 'package:screen_retriever/screen_retriever.dart';

const _displayManager = nativeapi.DisplayManager.instance;

nativeapi.Rectangle calcWindowBounds() {
  try {
    final windowSize = Pref.windowSize;
    final clamped = calcWindowPosition(windowSize);
    return nativeapi.Rectangle(
      x: clamped.dx,
      y: clamped.dy,
      width: clamped.width,
      height: clamped.height,
    );
  } catch (e) {
    // 拿不到显示器信息（无平台 host、合成器异常）时用默认尺寸居中，绝不让异常
    // 冒到 `main()`：它后面的 `window.show()` 就不会执行，桌面端表现为无窗口。
    if (kDebugMode) debugPrint('calcWindowBounds error: $e');
    return const nativeapi.Rectangle(x: 0, y: 0, width: 1180, height: 720);
  }
}

/// 恢复窗口位置时同步裁剪尺寸到显示器 workArea，避免窗口（尤其是历史遗留
/// 的全屏尺寸）压在 phosh 等面板占用的独占区下面。
({double dx, double dy, double width, double height}) _clampToWorkArea(
  nativeapi.Rectangle workArea,
  Size windowSize,
  Offset position,
) {
  final double width = windowSize.width.clamp(0.0, workArea.width);
  final double height = windowSize.height.clamp(0.0, workArea.height);
  final double dx = position.dx.clamp(
    workArea.x,
    workArea.x + workArea.width - width,
  );
  final double dy = position.dy.clamp(
    workArea.y,
    workArea.y + workArea.height - height,
  );
  return (dx: dx, dy: dy, width: width, height: height);
}

({double dx, double dy, double width, double height}) calcWindowPosition(
  Size windowSize,
) {
  final displays = _displayManager.getAll();
  final cursorPosition = _displayManager.getCursorPosition().toOffset();

  final currentDisplay =
      displays.firstWhereOrNull(
        (display) => (display.position.toOffset() & display.size.toSize())
            .contains(cursorPosition),
      ) ??
      _displayManager.getPrimary();

  if (currentDisplay == null) {
    return (dx: 0, dy: 0, width: windowSize.width, height: windowSize.height);
  }

  final workArea = currentDisplay.workArea;

  // 旋转跨方向恢复：windowSize 是上次会话方向下存的（如竖屏 634x966 在横屏
  // workArea 1013x634 上），先按旧纵横比建窗再 maximize 会让启动首帧按错误
  // 方向布局（侧栏/底栏槽位翻转、内容压进面板），且每次随机。纵横比明显
  // 不符时直接给 workArea 全尺寸（配合 main.dart 近全屏→maximize 路径）。
  final windowAspect =
      windowSize.width / (windowSize.height == 0 ? 1 : windowSize.height);
  final workAspect =
      workArea.width / (workArea.height == 0 ? 1 : workArea.height);
  if (workAspect > 0 &&
      ((windowAspect - workAspect) / workAspect).abs() > 0.25) {
    return (
      dx: workArea.x.toDouble(),
      dy: workArea.y.toDouble(),
      width: workArea.width.toDouble(),
      height: workArea.height.toDouble(),
    );
  }

  final windowPosition = Pref.windowPosition;
  if (windowPosition != null) {
    try {
      final dx = windowPosition[0];
      final dy = windowPosition[1];
      if (dx >= 0 && dy >= 0) {
        return _clampToWorkArea(workArea, windowSize, Offset(dx, dy));
      }
    } catch (_) {}
  }

  return _clampToWorkArea(
    workArea,
    windowSize,
    Offset(
      workArea.x + (workArea.width - windowSize.width) / 2,
      workArea.y + (workArea.height - windowSize.height) / 2,
    ),
  );
}
