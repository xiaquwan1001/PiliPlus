import 'package:piliplusplus/common/style/app_metrics.dart';
import 'package:material_ui/material_ui.dart';

/// 工具条图标按钮（Batch11 M1）：
///
/// - 视觉尺寸/图标尺寸读 [AppMetrics]（紧凑档更小，缩放/宽度解耦）；
/// - 外层 [ConstrainedBox] 保证**可点区域** ≥ [AppMetrics.targetMin]（48 dp）：
///   视觉尺寸可以小，可点区域不许小（M3 触控靶下限）。
class ToolbarIconButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final Icon icon;
  final bool selected;
  final String? tooltip;

  const ToolbarIconButton({
    super.key,
    this.onPressed,
    required this.icon,
    required this.selected,
    this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    // 宽度只在竖向取 48 触控靶：横向若也撑到 48，一行 6 图标 + 发表按钮
    // 在 300 dp 屏上必然溢出（实测 +60 px / 5 个按钮）。横向可点性由
    // `AppMetrics.minCenterDistance` 与间距 token 保证。
    return SizedBox(
      width: AppMetrics.iconButton(context),
      height: AppMetrics.targetMin,
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: icon,
        iconSize: AppMetrics.iconM(context),
        highlightColor: colorScheme.secondaryContainer,
        color: selected
            ? colorScheme.onSecondaryContainer
            : colorScheme.outline,
        style: ButtonStyle(
          padding: const WidgetStatePropertyAll(EdgeInsets.zero),
          backgroundColor: WidgetStatePropertyAll(
            selected ? colorScheme.secondaryContainer : null,
          ),
        ),
      ),
    );
  }
}
