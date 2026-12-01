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
