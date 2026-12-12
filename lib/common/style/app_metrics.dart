import 'package:material_ui/material_ui.dart';

/// 交互层设计 token：间距 / 图标 / 图标按钮尺寸 / 触控靶。
///
/// 定位（Batch11 方案 B）：界面缩放是 binding 层的全局 dpr 变换，交互控件
/// 若写死固定 dp，在窄有效宽（如 300 dp 机开 1.15 缩放 ⇒ 有效宽 ≈261 dp）
/// 下必然溢出。因此交互层的「间距/图标/图标按钮」改为按**紧凑档**取值，
/// 让交互层随有效宽自动收紧——与缩放彻底解耦。
///
/// 硬约束：本文件**不得**读取偏好里的界面缩放值（交互控件不随缩放变化，
/// 用户裁定；`test/metrics/interaction_scale_test.dart` 有源码层断言），
/// 也不得出现被禁的字面量（见同测试对 toolbar_icon_button 的断言）。
abstract final class AppMetrics {
  /// 紧凑档判据：有效宽 < 320 dp（2026-12 Batch11 M1 时的局部实现）。
  ///
  /// 注意：`lib/utils/compact_layout.dart`（L-scale lane 的 `isCompactLayout`）
  /// 尚未合入 main；待其合入后应删除本判据、改为复用那份实现（判据口径一致：
  /// width < 320）。
  static bool isCompactLayout(BuildContext context) =>
      MediaQuery.sizeOf(context).width < 320;

  // ---- 间距（compact / normal）----
  static double spaceXs(BuildContext context) => isCompactLayout(context) ? 4 : 4;
  static double spaceS(BuildContext context) => isCompactLayout(context) ? 4 : 8;
  static double spaceM(BuildContext context) => isCompactLayout(context) ? 8 : 12;
  static double spaceL(BuildContext context) => isCompactLayout(context) ? 12 : 16;

  // ---- 图标（compact / normal）----
  static double iconS(BuildContext context) => 20;
  static double iconM(BuildContext context) => isCompactLayout(context) ? 20 : 22;
  static double iconL(BuildContext context) => isCompactLayout(context) ? 22 : 24;

  /// 图标按钮视觉尺寸（compact 32 / normal 36）。
  ///
  /// 视觉尺寸可以小，**可点区域不许小**：compact 档 32 dp < M3 触控靶下限，
  /// 使用方必须靠外层 `ConstrainedBox(minWidth/minHeight: targetMin)` 或
  /// padding 把命中区补足到 [targetMin]。
  static double iconButton(BuildContext context) =>
      isCompactLayout(context) ? 32 : 36;

  /// 触控靶下限（M3 48 dp）：任何档位都不得低于它。
  static const double targetMin = 48;
}
