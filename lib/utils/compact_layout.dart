import 'package:piliplusplus/utils/storage_pref.dart';
import 'package:flutter/widgets.dart' show BuildContext, MediaQuery;

/// 紧凑布局判定的有效宽阈值（单位 dp）。
///
/// 「有效宽」= 硬件逻辑宽 ÷ uiScale：`MyApp.scaledMediaQuery` 已经把
/// `MediaQuery.size` 除过 uiScale，所以这里直接读 `MediaQuery.sizeOf` 即可。
/// 阈值取自 Batch10 布局回归矩阵：300 dp × 1.15 ≈ 261 dp 必须走紧凑档；
/// 360 dp × 1.0 = 360 dp 属正常档；取 320 为二者的中界（320 本身算正常档）。
const double compactWidthThreshold = 320.0;

/// 有效宽是否落入紧凑档（< [compactWidthThreshold]）。
///
/// Batch11 M2：支持「紧凑模式」三态 override（`Pref.compactMode`，`bool?`）：
/// null=自动（按阈值判定）/ true=强制紧凑 / false=强制常规。自动档阈值不变。
bool isCompactLayout(BuildContext context) {
  final bool? forced = Pref.compactMode;
  if (forced != null) return forced;
  return MediaQuery.sizeOf(context).width < compactWidthThreshold;
}
