import 'dart:io';

import 'package:PiliPlus/utils/device_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// `Pref.uiScale` 读取时 clamp 到 `DeviceUtils.{min,max}SupportedUiScale`（Batch10 L-scale）。
///
/// 口径：上限 1.5 = 布局回归矩阵覆盖到的最高档（uiScale ∈ {1.0,1.15,1.3,1.5} × 硬件宽
/// {300,360}）；存量 2.0 只在读路径收口，不强行改写 Hive；写回仍由设置页保存时发生。
///
/// 阴性对照（改回旧实现 → 本文件变红）：
/// - `Pref.uiScale` 去掉 clamp（读 2.0 返回 2.0）：第 1 组「存 2.0 ⇒ 读 1.5」红；
/// - 常量与设置页脱钩（两处各写字面量）：第 2 组「单一来源」红。
void main() {
  late Directory tempDir;
  late Box<dynamic> setting;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-l-scale-clamp-');
    Hive.init(tempDir.path);
    setting = await Hive.openBox<dynamic>('setting');
    GStorage.setting = setting;
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  tearDown(() async {
    await setting.clear();
  });

  group('Pref.uiScale 读取 clamp 四态', () {
    test('存 2.0 ⇒ 读 1.5（存量越界用户在读路径收口）', () async {
      await setting.put(SettingBoxKey.uiScale, 2.0);
      expect(Pref.uiScale, DeviceUtils.maxSupportedUiScale);
      expect(Pref.uiScale, 1.5);
    });

    test('存 1.5 ⇒ 读 1.5', () async {
      await setting.put(SettingBoxKey.uiScale, 1.5);
      expect(Pref.uiScale, 1.5);
    });

    test('存 0.4 ⇒ 读 0.5（下限同样收口）', () async {
      await setting.put(SettingBoxKey.uiScale, 0.4);
      expect(Pref.uiScale, DeviceUtils.minSupportedUiScale);
      expect(Pref.uiScale, 0.5);
    });

    test('存 1.15 ⇒ 读 1.15（界内值原样透传）', () async {
      await setting.put(SettingBoxKey.uiScale, 1.15);
      expect(Pref.uiScale, 1.15);
    });

    test('未存 ⇒ 读默认值且默认值本身在界内', () {
      expect(Pref.uiScale, DeviceUtils.defaultUiScale);
      expect(
        DeviceUtils.defaultUiScale,
        allOf(
          greaterThanOrEqualTo(DeviceUtils.minSupportedUiScale),
          lessThanOrEqualTo(DeviceUtils.maxSupportedUiScale),
        ),
      );
    });
  });

  group('上限常量单一来源', () {
    test('DeviceUtils 常量即矩阵口径值', () {
      expect(DeviceUtils.maxSupportedUiScale, 1.5);
      expect(DeviceUtils.minSupportedUiScale, 0.5);
    });

    test('设置页滑块/提示引用同一常量（源码相对位置断言）', () {
      final src = File('lib/pages/setting/models/style_settings.dart')
          .readAsStringSync();
      // 滑块 min/max、hintText、输入校验都必须取自 DeviceUtils 常量，
      // 不允许再出现字面量 0.5/2.0 的第二来源。
      expect(src.contains('DeviceUtils.maxSupportedUiScale'), isTrue,
          reason: 'style_settings.dart 必须引用 DeviceUtils.maxSupportedUiScale');
      expect(src.contains('DeviceUtils.minSupportedUiScale'), isTrue,
          reason: 'style_settings.dart 必须引用 DeviceUtils.minSupportedUiScale');
      expect(src.contains("'0.50 - 2.00'"), isFalse,
          reason: '旧字面量 hintText 已漂移，必须删除');
      expect(src.contains('const maxUiScale = 2.0'), isFalse,
          reason: '旧字面量上限必须删除');
      // hint 文案由常量插值生成（无第二字面量来源）。
      expect(src.contains('toStringAsFixed(2)} - '), isTrue);
    });
  });
}
