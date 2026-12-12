import 'package:piliplusplus/common/style.dart';
import 'package:piliplusplus/utils/extension/theme_ext.dart';
import 'package:piliplusplus/utils/font_utils.dart';
import 'package:piliplusplus/utils/storage_pref.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoThemeData;
import 'package:flutter/foundation.dart' show PlatformDispatcher;
import 'package:material_ui/material_ui.dart';

abstract final class ThemeUtils {
  static late ThemeData lightTheme;

  static late ThemeData darkTheme;

  static late ThemeMode themeMode;

  static ThemeData get theme {
    if (themeMode == .dark ||
        (themeMode == .system &&
            PlatformDispatcher.instance.platformBrightness == .dark)) {
      return darkTheme;
    }
    return lightTheme;
  }

  static bool get isDarkMode => theme.isDark;

  static String themeUrl(bool isDark) =>
      'native.theme=${isDark ? 2 : 1}&night=${isDark ? 1 : 0}';

  static ThemeData getThemeData({
    required ColorScheme colorScheme,
    required bool isDynamic,
  }) {
    // 亮/暗只看 colorScheme 自身，不再信调用方传参（防把亮色主题当暗色派生）。
    final isDark = colorScheme.brightness == .dark;
    final fontWeight = Pref.appFontWeight;
    // 3.49 起官方 arm64 Linux 引擎链了 libfontconfig（flutter#180235），
    // 系统 CJK 字体回退可用，不再需要随包字体兜底。
    final fontFamily = FontUtils.fontFamily;

    TextTheme? textTheme;
    if (fontWeight != .normal) {
      final textStyle = TextStyle(fontWeight: fontWeight);
      textTheme = TextTheme(
        displayLarge: textStyle,
        displayMedium: textStyle,
        displaySmall: textStyle,
        headlineLarge: textStyle,
        headlineMedium: textStyle,
        headlineSmall: textStyle,
        titleLarge: textStyle,
        titleMedium: textStyle,
        titleSmall: textStyle,
        bodyLarge: textStyle,
        bodyMedium: textStyle,
        bodySmall: textStyle,
        labelLarge: textStyle,
        labelMedium: textStyle,
        labelSmall: textStyle,
      );
    }

    final theme = ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      fontFamily: fontFamily,
      textTheme: textTheme,
      appBarTheme: AppBarTheme(
        elevation: 0,
        titleSpacing: 0,
        centerTitle: false,
        scrolledUnderElevation: 0,
        backgroundColor: colorScheme.surface,
        titleTextStyle: TextStyle(
          fontSize: 16,
          fontWeight: fontWeight,
          fontFamily: fontFamily,
          color: colorScheme.onSurface,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        surfaceTintColor: isDark ? colorScheme.surfaceContainerHighest : null,
      ),
      snackBarTheme: SnackBarThemeData(
        elevation: 20,
        actionTextColor: colorScheme.primary,
        closeIconColor: colorScheme.secondary,
        backgroundColor: colorScheme.secondaryContainer,
        contentTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontWeight: fontWeight,
          color: colorScheme.onSecondaryContainer,
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        surfaceTintColor: isDark ? colorScheme.surfaceContainerHighest : null,
      ),
      cardTheme: CardThemeData(
        elevation: 1,
        margin: EdgeInsets.zero,
        shadowColor: Colors.transparent,
        surfaceTintColor: isDark ? colorScheme.onSurfaceVariant : null,
      ),
      progressIndicatorTheme: isDark
          ? ProgressIndicatorThemeData(
              // ignore: deprecated_member_use
              year2023: false,
              refreshBackgroundColor: colorScheme.onInverseSurface,
            )
          // ignore: deprecated_member_use
          : const ProgressIndicatorThemeData(year2023: false),
      dialogTheme: DialogThemeData(
        titleTextStyle: TextStyle(
          fontSize: 18,
          fontWeight: fontWeight,
          fontFamily: fontFamily,
          color: colorScheme.onSurface,
        ),
        backgroundColor: colorScheme.surface,
        constraints: const BoxConstraints(minWidth: 280, maxWidth: 420),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: colorScheme.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: Style.bottomSheetRadius,
        ),
      ),
      // ignore: deprecated_member_use
      sliderTheme: const SliderThemeData(year2023: false),
      tooltipTheme: TooltipThemeData(
        textStyle: TextStyle(
          fontSize: 14,
          color: Colors.white,
          fontFamily: fontFamily,
          fontWeight: fontWeight,
        ),
        decoration: const BoxDecoration(
          color: Color(0xE6616161), // Colors.grey[700]!.withValues(alpha: 0.9)
          borderRadius: BorderRadius.all(Radius.circular(4)),
        ),
      ),
      cupertinoOverrideTheme: CupertinoThemeData(
        selectionHandleColor: colorScheme.primary,
      ),
      switchTheme: const SwitchThemeData(
        padding: .zero,
        materialTapTargetSize: .shrinkWrap,
        thumbIcon: WidgetStateProperty<Icon?>.fromMap(
          <WidgetStatesConstraint, Icon?>{
            WidgetState.selected: Icon(Icons.done),
            WidgetState.any: null,
          },
        ),
      ),
      expansionTileTheme: const ExpansionTileThemeData(
        shape: Border(),
        collapsedShape: Border(),
      ),
      listTileTheme: const ListTileThemeData(controlAffinity: .leading),
      filledButtonTheme: const FilledButtonThemeData(
        style: ButtonStyle(
          shadowColor: WidgetStatePropertyAll(Colors.transparent),
        ),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: ZoomPageTransitionsBuilder(),
        },
      ),
    );
    if (isDark && Pref.isPureBlackTheme) {
      return pureBlackFrom(theme);
    }
    return theme;
  }

  /// 纯黑（OLED）派生：surface 系压到 `#000`，但容器系/outline 仍从当前
  /// `colorScheme`（即当前 seed）按比例压暗，并补齐 `darkenTheme` 时代漏掉的
  /// M3 token（surfaceContainerLow/Lowest、surfaceDim/Bright、outline*、
  /// onSurfaceVariant），使纯黑主题保留主题色层次、同一屏不再「纯黑 + 近黑」混排。
  ///
  /// `dividerColor` 必须显式给：`ThemeData` 在构造时把它固化成
  /// `colorScheme.outline`（M3 分支），`copyWith(colorScheme:)` 不会重算，
  /// 不补就会停在纯黑派生前的 seed outline（比容器系亮一档）。其余同类的
  /// 非重算字段：`canvasColor` 已显式 `#000`；`shadowColor` 默认即
  /// `Colors.black`；`hintColor` 是固定的 `Colors.white60`、不从 `colorScheme`
  /// 派生，不存在「停在旧 seed」的问题。
  static ThemeData pureBlackFrom(ThemeData base) {
    final colorScheme = base.colorScheme;
    // 分割线用派生后的 outlineVariant（比 outline.darken(0.2) 再暗一档）。
    final outlineVariant = colorScheme.outlineVariant.darken(0.3);
    final containerLowest = colorScheme.surfaceContainerLowest.darken(0.8);
    final containerLow = colorScheme.surfaceContainerLow.darken(0.7);
    final container = colorScheme.surfaceContainer.darken(0.6);
    final containerHigh = colorScheme.surfaceContainerHigh.darken(0.5);
    final containerHighest = colorScheme.surfaceContainerHighest.darken(0.4);
    return base.copyWith(
      canvasColor: Colors.black,
      scaffoldBackgroundColor: Colors.black,
      dividerColor: outlineVariant,
      appBarTheme: base.appBarTheme.copyWith(
        backgroundColor: Colors.black,
      ),
      cardTheme: base.cardTheme.copyWith(color: container),
      dialogTheme: base.dialogTheme.copyWith(backgroundColor: container),
      bottomSheetTheme: base.bottomSheetTheme.copyWith(
        backgroundColor: container,
      ),
      bottomNavigationBarTheme: base.bottomNavigationBarTheme.copyWith(
        backgroundColor: container,
      ),
      navigationBarTheme: base.navigationBarTheme.copyWith(
        backgroundColor: container,
      ),
      navigationRailTheme: base.navigationRailTheme.copyWith(
        backgroundColor: Colors.black,
      ),
      popupMenuTheme: base.popupMenuTheme.copyWith(color: container),
      colorScheme: colorScheme.copyWith(
        primary: colorScheme.primary.darken(0.1),
        onPrimary: colorScheme.onPrimary.darken(0.1),
        primaryContainer: colorScheme.primaryContainer.darken(0.1),
        onPrimaryContainer: colorScheme.onPrimaryContainer.darken(0.1),
        inversePrimary: colorScheme.inversePrimary.darken(0.1),
        secondary: colorScheme.secondary.darken(0.05),
        onSecondary: colorScheme.onSecondary.darken(0.05),
        secondaryContainer: colorScheme.secondaryContainer.darken(0.05),
        onSecondaryContainer: colorScheme.onSecondaryContainer.darken(0.05),
        error: colorScheme.error.darken(0.05),
        surface: Colors.black,
        surfaceDim: Colors.black,
        surfaceBright: colorScheme.surfaceBright.darken(0.3),
        surfaceContainerLowest: containerLowest,
        surfaceContainerLow: containerLow,
        surfaceContainer: container,
        surfaceContainerHigh: containerHigh,
        surfaceContainerHighest: containerHighest,
        onSurface: colorScheme.onSurface.darken(0.15),
        onSurfaceVariant: colorScheme.onSurfaceVariant.darken(0.1),
        outline: colorScheme.outline.darken(0.2),
        outlineVariant: outlineVariant,
        surfaceTint: colorScheme.surfaceTint.darken(),
        inverseSurface: colorScheme.inverseSurface.darken(),
        onInverseSurface: colorScheme.onInverseSurface.darken(),
      ),
    );
  }
}
