import 'package:PiliPlus/common/style/app_metrics.dart';
import 'package:material_ui/material_ui.dart';

/// 工具条图标按钮（Batch11 M1）：
///
/// - 视觉尺寸/图标尺寸读 [AppMetrics]（紧凑档 32/20，普通档 36/22），
///   不再写死 36（缩放/宽度解耦）；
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
    return ConstrainedBox(
      constraints: const BoxConstraints(
        minWidth: AppMetrics.targetMin,
        minHeight: AppMetrics.targetMin,
      ),
      child: Center(
        child: SizedBox(
          width: AppMetrics.iconButton(context),
          height: AppMetrics.iconButton(context),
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
        ),
      ),
    );
  }
}
