import 'dart:io' show Platform;
import 'dart:ui' show Size;

import 'package:piliplusplus/utils/device_utils.dart';
import 'package:flutter_test/flutter_test.dart';

// elden 实机：面板 1904x3040，wlr-randr Scale 3.000000，横屏逻辑尺寸约
// 1013x635，physical size 118x190mm（≈8.8 寸 / 407ppi）。
const _tabletPhysicalSize = Size(3040, 1904);
const _tabletDpr = 3.0;

void main() {
  testWidgets('linux 平板（shortestSide>=600 且 dpr>=2）命中平板默认值', (
    tester,
  ) async {
    tester.view.physicalSize = _tabletPhysicalSize;
    tester.view.devicePixelRatio = _tabletDpr;
    addTearDown(tester.view.reset);

    expect(DeviceUtils.isTablet, isTrue);
    expect(DeviceUtils.isLinuxTablet, Platform.isLinux);
    expect(DeviceUtils.defaultUiScale, Platform.isLinux ? 1.2 : 1.0);
  });

  testWidgets('dpr=1 的桌面窗口不命中平板默认值', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    expect(DeviceUtils.isTablet, isTrue);
    expect(DeviceUtils.isLinuxTablet, isFalse);
    expect(DeviceUtils.defaultUiScale, 1.0);
  });

  testWidgets('手机尺寸的窗口不命中平板默认值', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    expect(DeviceUtils.isTablet, isFalse);
    expect(DeviceUtils.isLinuxTablet, isFalse);
    expect(DeviceUtils.defaultUiScale, 1.0);
  });
}
