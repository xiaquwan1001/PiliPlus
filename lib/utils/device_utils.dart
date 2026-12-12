import 'dart:io' show Platform, exit;

import 'package:PiliPlus/utils/android/bindings.g.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding, Size;
import 'package:nativeapi/nativeapi.dart' as nativeapi show Size;
import 'package:win32/win32.dart' as kernel32;

abstract final class DeviceUtils {
  static final int sdkInt = AndroidHelper.sdkInt();

  static final isChromeOS = Platform.isAndroid && AndroidHelper.isChromeOS;

  static bool get isTablet {
    return size.shortestSide >= 600;
  }

  /// 桌面端（Linux 触摸平板）是否按平板布局取默认值。
  /// 上游没有「输入模态」维度，Flutter 也没有可靠的触摸屏 API，这里用两个
  /// 已有信号近似：窗口 shortestSide>=600（与 MediaQuery.isTablet 同口径）
  /// 表示平板尺寸，devicePixelRatio>=2 表示合成器按移动面板密度缩放，
  /// 据此排除 DPR=1 的桌面显示器，避免 1080p 笔记本也吃到平板默认值。
  static bool get isLinuxTablet =>
      Platform.isLinux && isTablet && _devicePixelRatio >= 2;

  static double get _devicePixelRatio =>
      WidgetsBinding.instance.platformDispatcher.views.first.devicePixelRatio;

  /// 平板默认界面缩放：1904x3040@scale3 的面板上 1dp≈0.187mm（407ppi÷3），
  /// 8.8 寸面板在平板视距下 14sp 正文只有≈2.6mm；1.2 拉到≈3.1mm、48dp
  /// 触摸靶 9.0→10.8mm，内容仍有≈844dp 宽（侧栏 108dp 占 12.8%）。
  /// 桌面（DPR=1）保持 1.0。
  static double get defaultUiScale => isLinuxTablet ? 1.2 : 1.0;

  /// 全局界面缩放的可调上下限（单一来源：设置页滑块/输入校验/Pref clamp 都引用这里）。
  /// 上限依据 = Batch10 布局回归矩阵覆盖到的最高档
  /// （`uiScale ∈ {1.0,1.15,1.3,1.5}` × 硬件宽 {300,360} dp）；要抬高必须先扩矩阵，
  /// 否则 300 dp 硬件宽在更高缩放下有效宽 < 300/1.5，全站按 360 dp 设计的布局必然溢出。
  static const double maxSupportedUiScale = 1.5;
  static const double minSupportedUiScale = 0.5;

  static Size get size {
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    return view.physicalSize / view.devicePixelRatio;
  }

  /// 文本输入是否由屏幕内软键盘承担（即需要为软键盘让位）。
  ///
  /// 与 [PlatformUtils.isMobile] 的唯一区别在 Linux：接物理键盘的桌面 Linux
  /// 不需要键盘避让；短边 ≥ 600 的 Linux 平板跑 phosh 一类移动合成器，软键盘
  /// 会盖住窗口底部，必须按移动端处理。只在需要键盘的路径上用它，不要替代
  /// isMobile（媒体通知、权限、文件路径等仍按 OS 区分）。
  static bool get usesOnScreenKeyboard =>
      PlatformUtils.isMobile || (Platform.isLinux && isTablet);

  static String get platformName => PlatformUtils.isDesktop
      ? 'desktop'
      : isTablet
      ? 'pad'
      : 'phone';

  static void exitApp() {
    if (Platform.isWindows) {
      // flutter_inappwebview
      // 6.2.0-beta.2+ https://github.com/pichillilorenzo/flutter_inappwebview/issues/2482
      // 6.1.5 https://github.com/pichillilorenzo/flutter_inappwebview/issues/2512#issuecomment-3031039587
      final hProcess = kernel32.GetCurrentProcess();
      kernel32.TerminateProcess(hProcess, 0);
    } else {
      exit(0);
    }
  }

  static const desktopMinSize = nativeapi.Size(width: 400, height: 720);
}
