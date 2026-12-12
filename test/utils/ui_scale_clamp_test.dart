import 'dart:io';
import 'dart:ui' show Size;

import 'package:piliplusplus/utils/device_utils.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:piliplusplus/utils/storage_key.dart';
import 'package:piliplusplus/utils/storage_pref.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// `Pref.uiScale` 读取 clamp 与 `DeviceUtils.maxUiScaleFor` 相对上限（Batch10 L-scale）。
///
/// 口径：唯一判据 = **保证有效宽 ≥ 260 dp**（有效宽 = 硬件逻辑宽 ÷ uiScale）。
/// 上限 = min(硬件宽/260, 1.5)：300 dp ⇒ ≈1.15、360 dp ⇒ ≈1.38、411 dp 起 ⇒ 1.5（固定上限，
/// = 布局回归矩阵覆盖到的最高档）。存量越界值只在读路径收口，不强行改写 Hive。
///
/// 挂死教训（run 48918644404 / 48921849801）：
/// - 纯 `test()` 里走 `DeviceUtils.size` 会因 WidgetsBinding 未初始化直接抛（不是挂）；
///   需要 binding 的用例一律 `testWidgets`；
/// - `testWidgets` 是 FakeAsync 区，Hive 真异步 IO 必须包 `tester.runAsync`，否则挂到超时。
///
/// 阴性对照（改回旧实现 → 本文件变红）：
/// - `maxUiScaleFor` 去掉 relative 分支（恒返 fixedMaxUiScale）：300/360 dp 两组红；
/// - `Pref.uiScale` 去掉 clamp：四态组红；
/// - 常量/算法与设置页脱钩：单一来源组红。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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

  setUp(() async {
    // 每个用例前清箱，避免前序用例的存量值污染「未存」用例。
    await setting.clear();
  });

  group('maxUiScaleFor 三种屏（相对上限口径）', () {
    test('硬件宽 300 dp ⇒ 上限 ≈1.15（300/260）', () {
      expect(DeviceUtils.maxUiScaleFor(300), moreOrLessEquals(1.15, epsilon: 0.01));
      expect(
        DeviceUtils.maxUiScaleFor(300),
        300 / DeviceUtils.minEffectiveWidth,
      );
    });

    test('硬件宽 360 dp ⇒ 上限 ≈1.38（360/260）', () {
      expect(DeviceUtils.maxUiScaleFor(360), moreOrLessEquals(1.38, epsilon: 0.01));
      expect(
        DeviceUtils.maxUiScaleFor(360),
        360 / DeviceUtils.minEffectiveWidth,
      );
    });

    test('硬件宽 411 dp ⇒ 相对上限 1.58 被固定上限压到 1.5', () {
      expect(DeviceUtils.maxUiScaleFor(411), 1.5);
      expect(DeviceUtils.maxUiScaleFor(411), DeviceUtils.fixedMaxUiScale);
    });

    test('clampUiScale 接受 width 注入（不与 DeviceUtils.size 硬耦合）', () {
      expect(DeviceUtils.clampUiScale(2.0, 300), moreOrLessEquals(1.15, epsilon: 0.01));
      expect(DeviceUtils.clampUiScale(0.4, 300), 0.5);
      expect(DeviceUtils.clampUiScale(1.15, 360), 1.15);
    });
  });

  group('Pref.uiScale 读取 clamp 四态（300 dp 屏，上限 ≈1.15）', () {
    // 前置：把测试视图设成硬件宽 300 dp（physical 900 @ dpr 3）。
    void usePhone300(WidgetTester tester) {
      tester.view.physicalSize = const Size(900, 1950);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
    }

    testWidgets('存 2.0 ⇒ 读 1.15（存量越界用户在读路径收口）', (tester) async {
      usePhone300(tester);
      // `setting.put` 是真异步 IO，必须经 runAsync 送出 FakeAsync 区。
      await tester.runAsync(() => setting.put(SettingBoxKey.uiScale, 2.0));
      expect(Pref.uiScale, DeviceUtils.maxUiScaleFor(300));
      expect(Pref.uiScale, moreOrLessEquals(1.15, epsilon: 0.01));
    });

    testWidgets('存 1.5 ⇒ 读 1.15（同屏相对上限压过矩阵最高档）', (tester) async {
      usePhone300(tester);
      await tester.runAsync(() => setting.put(SettingBoxKey.uiScale, 1.5));
      expect(Pref.uiScale, DeviceUtils.maxUiScaleFor(300));
    });

    testWidgets('存 0.4 ⇒ 读 0.5（下限同样收口）', (tester) async {
      usePhone300(tester);
      await tester.runAsync(() => setting.put(SettingBoxKey.uiScale, 0.4));
      expect(Pref.uiScale, DeviceUtils.minSupportedUiScale);
      expect(Pref.uiScale, 0.5);
    });

    testWidgets('存 1.15 ⇒ 读 1.15（界内值原样透传）', (tester) async {
      usePhone300(tester);
      await tester.runAsync(() => setting.put(SettingBoxKey.uiScale, 1.15));
      expect(Pref.uiScale, 1.15);
    });

    testWidgets('未存 ⇒ 读默认值且默认值在本屏上限内', (tester) async {
      usePhone300(tester);
      expect(Pref.uiScale, DeviceUtils.defaultUiScale);
      expect(Pref.uiScale, lessThanOrEqualTo(DeviceUtils.maxUiScaleFor(300)));
    });
  });

  group('硬件宽注入：同一存量值随屏宽读出不同上限', () {
    testWidgets('存 1.5：300 dp 屏读 ≈1.15，411 dp 屏读 1.5', (tester) async {
      await tester.runAsync(() => setting.put(SettingBoxKey.uiScale, 1.5));

      tester.view.physicalSize = const Size(900, 1950);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      expect(DeviceUtils.size.width, 300);
      expect(Pref.uiScale, DeviceUtils.maxUiScaleFor(300));

      tester.view.physicalSize = const Size(1233, 2400);
      tester.view.devicePixelRatio = 3.0;
      expect(DeviceUtils.size.width, 411);
      expect(Pref.uiScale, DeviceUtils.fixedMaxUiScale);
    });
  });

  group('上限单一来源', () {
    test('DeviceUtils 固定值即矩阵口径', () {
      expect(DeviceUtils.fixedMaxUiScale, 1.5);
      expect(DeviceUtils.minSupportedUiScale, 0.5);
      expect(DeviceUtils.minEffectiveWidth, 260.0);
    });

    test('设置页滑块/提示引用同一算法（源码相对位置断言）', () {
      final src = File('lib/pages/setting/models/style_settings.dart')
          .readAsStringSync();
      expect(src.contains('DeviceUtils.maxUiScaleFor'), isTrue,
          reason: '滑块 max 必须走 DeviceUtils.maxUiScaleFor');
      expect(src.contains('DeviceUtils.minSupportedUiScale'), isTrue,
          reason: '滑块 min 必须引用 DeviceUtils.minSupportedUiScale');
      expect(src.contains('DeviceUtils.minEffectiveWidth'), isTrue,
          reason: '副标题必须引用 minEffectiveWidth');
      expect(src.contains("'0.50 - 2.00'"), isFalse,
          reason: '旧字面量 hintText 已漂移，必须删除');
      expect(src.contains('const maxUiScale = 2.0'), isFalse,
          reason: '旧字面量上限必须删除');
      // hint 文案由算法插值生成（无第二字面量来源）。
      expect(src.contains('toStringAsFixed(2)} - '), isTrue);
    });
  });
}
