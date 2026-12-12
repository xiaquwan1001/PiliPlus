import 'package:material_ui/material_ui.dart';
import 'package:piliplusplus/utils/compact_layout.dart' as compact_layout;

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
  /// 紧凑档判据：唯一实现在 `lib/utils/compact_layout.dart`（有效宽小于
  /// `compactWidthThreshold`，且支持「紧凑模式」三态 override）。本文件只转发，
  /// 不保留判据副本。
  static bool isCompactLayout(BuildContext context) =>
      compact_layout.isCompactLayout(context);

  // ---- 间距（compact / normal）----
  /// 行内最小间距：紧凑/常规两档同为 4 dp（唯一不分档的间距 token）。
  static double spaceXs(BuildContext context) => 4;
  static double spaceS(BuildContext context) =>
      isCompactLayout(context) ? 4 : 8;
  static double spaceM(BuildContext context) =>
      isCompactLayout(context) ? 8 : 12;
  static double spaceL(BuildContext context) =>
      isCompactLayout(context) ? 12 : 16;

  // ---- 图标（compact / normal）----
  /// 行内小图标（动态卡操作按钮里的 16 dp 图标；compact 14 / normal 16）。
  static double iconXs(BuildContext context) =>
      isCompactLayout(context) ? 14 : 16;
  static double iconS(BuildContext context) => 20;
  static double iconM(BuildContext context) =>
      isCompactLayout(context) ? 20 : 22;
  static double iconL(BuildContext context) =>
      isCompactLayout(context) ? 22 : 24;

  /// 图标按钮占位宽（compact 32 / normal 36）。
  ///
  /// 横向不可能做到 48：一行 6 个图标 + 发表按钮在 300 dp 屏上根本放不下
  /// （6×48 + 间隙 + 发表 ≈ 400 dp）。因此本仓取「**纵向 48、横向 token**」：
  /// 高度恒为 [targetMin]，横向靠 [minCenterDistance] 保证不误触。
  static double iconButton(BuildContext context) =>
      isCompactLayout(context) ? 32 : 36;

  /// 竖向触控靶下限（M3 48 dp）。
  static const double targetMin = 48;

  /// 相邻可点中心的最小距离：≥44 dp（M3 「不得小于 48 的一半 + 相邻间距」的
  /// 工程折中；配合 36/32 的占位宽，实际中心距 = 占位宽 + 间隙）。
  static const double minCenterDistance = 44;

  /// 让相邻两项的中心距恰好达到 [minCenterDistance] 的间隙。
  ///
  /// 相邻两项的横向占位都是 [iconButton]，中心距 = 占位宽 + 间隙，因此
  /// 间隙 = [minCenterDistance] - [iconButton]（常规 8 / 紧凑 12）。行宽预算
  /// 一律写成 `n * iconButton(context) + (n - 1) * gapForCenterDistance(context)`，
  /// 别再手写 8/12/44 的字面量。
  static double gapForCenterDistance(BuildContext context) =>
      minCenterDistance - iconButton(context);
}
