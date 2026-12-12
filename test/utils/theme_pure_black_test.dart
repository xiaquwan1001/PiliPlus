import 'dart:io';

import 'package:piliplusplus/main.dart';
import 'package:piliplusplus/utils/extension/theme_ext.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:piliplusplus/utils/storage_key.dart';
import 'package:piliplusplus/utils/theme_utils.dart';
import 'package:flutter/foundation.dart' show Brightness;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart'
    show
        AppLifecycleState,
        Builder,
        Color,
        Colors,
        MaterialApp,
        MaterialPageRoute,
        Navigator,
        Scaffold,
        Text,
        TextButton,
        Theme,
        ThemeMode;

/// 纯黑主题（OLED）的构造契约（PLAN 2026-12-11 §3-5 + §7 语义）。
///
/// 语义（§7）：纯黑 = **深色外观的子选项**，全局生效；亮色外观永远不受它影响。
/// 因此断言：
/// 1. `darkTheme.colorScheme.surface` 只在「纯黑开」时是 `#000`；
/// 2. 纯黑开/关**不改变** `lightTheme`（逐 token 相等）；
/// 3. 纯黑派生补齐 M3 token（surfaceDim/Bright、surfaceContainerLow/Lowest、
///    outline*、onSurfaceVariant），且容器色从当前 seed 派生；
/// 4. `getThemeData` 的亮/暗判定来自 `colorScheme.brightness`，不再信调用方。
///
/// 阴性对照（改回旧实现 → 本文件变红）：
/// - `pureBlackFrom` 退回旧 `darkenTheme` 的 token 覆盖（漏 surfaceDim/Bright/
///   surfaceContainerLow/Lowest）：第 3 组红；
/// - `getThemeData` 的纯黑分支去掉 `isDark` 前置（亮色也派生纯黑）：第 2 组红；
/// - `getAllTheme` 不给 `darkTheme` 做纯黑派生：第 1 组红。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;
  late Box<dynamic> setting;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp(
      'piliplus-theme-pure-black-',
    );
    Hive.init(tempDir.path);
    setting = await Hive.openBox<dynamic>('setting');
    GStorage.setting = setting;
    GStorage.video = await Hive.openBox<dynamic>('video');
    GStorage.localCache = await Hive.openBox<dynamic>('localCache');
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  setUp(() async {
    await setting.clear();
  });

  /// 走生产入口 `MyApp.getAllTheme()`（main.dart 的赋值路径，而不是单测里手搓
  /// `getThemeData`），这样 light/dark 两份缓存的同步也一并被验证。
  void buildThemes({required bool pureBlack, int customColor = 0}) {
    setting
      ..put(SettingBoxKey.isPureBlackTheme, pureBlack)
      ..put(SettingBoxKey.dynamicColor, false)
      ..put(SettingBoxKey.customColor, customColor);
    MyApp.getAllTheme();
  }

  group('themeMode × 纯黑 8 格', () {
    // 3 种 themeMode × 纯黑开关 = 6 格；末 2 格换 seed，锁住容器色随主题色变化。
    // 「自动」模式的系统亮度由运行环境决定，flutter_test 无法注入到
    // PlatformDispatcher.instance，该两格只断言与 ThemeUtils.isDarkMode 一致。
    final combos =
        <({String name, ThemeMode mode, bool pureBlack, int customColor})>[
          (
            name: '亮色+纯黑关',
            mode: ThemeMode.light,
            pureBlack: false,
            customColor: 0,
          ),
          (
            name: '亮色+纯黑开',
            mode: ThemeMode.light,
            pureBlack: true,
            customColor: 0,
          ),
          (
            name: '暗色+纯黑关',
            mode: ThemeMode.dark,
            pureBlack: false,
            customColor: 0,
          ),
          (
            name: '暗色+纯黑开',
            mode: ThemeMode.dark,
            pureBlack: true,
            customColor: 0,
          ),
          (
            name: '自动+纯黑关',
            mode: ThemeMode.system,
            pureBlack: false,
            customColor: 0,
          ),
          (
            name: '自动+纯黑开',
            mode: ThemeMode.system,
            pureBlack: true,
            customColor: 0,
          ),
          (
            name: '暗色+纯黑开(蓝色 seed)',
            mode: ThemeMode.dark,
            pureBlack: true,
            customColor: 12,
          ),
          (
            name: '暗色+纯黑关(蓝色 seed)',
            mode: ThemeMode.dark,
            pureBlack: false,
            customColor: 12,
          ),
        ];

    for (final combo in combos) {
      test(combo.name, () {
        buildThemes(pureBlack: combo.pureBlack, customColor: combo.customColor);
        ThemeUtils.themeMode = combo.mode;

        expect(
          ThemeUtils.darkTheme.colorScheme.surface,
          combo.pureBlack ? Colors.black : isNot(Colors.black),
          reason: '暗色主题是否纯黑只由 Pref.isPureBlackTheme 决定',
        );
        expect(ThemeUtils.darkTheme.brightness, Brightness.dark);
        expect(ThemeUtils.lightTheme.brightness, Brightness.light);
      });
    }
  });

  group('纯黑不影响亮色外观', () {
    test('纯黑开关逐 token 不改变 lightTheme', () {
      buildThemes(pureBlack: false);
      final off = ThemeUtils.lightTheme;
      buildThemes(pureBlack: true);
      final on = ThemeUtils.lightTheme;

      expect(on.colorScheme.surface, isNot(Colors.black));
      expect(on.colorScheme, off.colorScheme);
      expect(on.scaffoldBackgroundColor, off.scaffoldBackgroundColor);
    });
  });

  group('纯黑派生补齐 M3 token 且随 seed 变化', () {
    test('容器/outline token 相互区分，不留 seed 原值', () {
      buildThemes(pureBlack: true);
      final scheme = ThemeUtils.darkTheme.colorScheme;

      expect(scheme.surface, Colors.black);
      expect(
        scheme.surfaceContainerLow,
        isNot(scheme.surfaceContainerHighest),
        reason: '纯黑派生必须区分容器层级',
      );
      expect(
        scheme.surfaceContainerLowest,
        isNot(scheme.surfaceContainer),
        reason: 'surfaceContainerLowest 不能在纯黑下退化成同一个值',
      );
      // 旧 darkenTheme 没写 surfaceDim/Bright/outline*，会保留 seed 的暗色原值。
      expect(scheme.surfaceDim, Colors.black);
      expect(scheme.surfaceBright, isNot(scheme.surfaceContainerHighest));
    });

    test('不同 seed 产出不同的容器色（纯黑不是与主题色无关的灰）', () {
      buildThemes(pureBlack: true, customColor: 0);
      final green = ThemeUtils.darkTheme.colorScheme;
      buildThemes(pureBlack: true, customColor: 12);
      final blue = ThemeUtils.darkTheme.colorScheme;

      expect(green.surface, blue.surface, reason: 'surface 恒为 OLED 黑');
      expect(
        green.surfaceContainer,
        isNot(blue.surfaceContainer),
        reason: '容器色必须从当前 seed 派生',
      );
      expect(green.outlineVariant, isNot(blue.outlineVariant));
    });

    test('纯黑关时暗色主题保持 seed 派生的 surface', () {
      buildThemes(pureBlack: false);
      expect(ThemeUtils.darkTheme.colorScheme.surface, isNot(Colors.black));
      expect(ThemeUtils.darkTheme.scaffoldBackgroundColor, isNot(Colors.black));
    });
  });

  test('getThemeData 的 isDark 由 colorScheme.brightness 决定', () {
    buildThemes(pureBlack: true);
    final lightDerived = ThemeUtils.getThemeData(
      colorScheme: ThemeUtils.lightTheme.colorScheme,
      isDynamic: false,
    );
    expect(lightDerived.brightness, Brightness.light);
    expect(lightDerived.colorScheme.surface, isNot(Colors.black));

    // 暗色 scheme + 纯黑开：即便调用方不传任何 isDark，也必须派生纯黑。
    final darkDerived = ThemeUtils.getThemeData(
      colorScheme: ThemeUtils.darkTheme.colorScheme,
      isDynamic: false,
    );
    expect(darkDerived.brightness, Brightness.dark);
    expect(darkDerived.colorScheme.brightness, Brightness.dark);
    expect(darkDerived.colorScheme.surface, Colors.black);
  });

  // E3 回归（REVIEW-TH Finding 1）：亮色下切纯黑也必须重建主题，
  // 否则暗色主题停在旧值（之后入夜仍是旧主题 / 关掉纯黑后仍纯黑）。
  test('纯黑开关在任何外观下都无条件重建主题（E3 回归）', () {
    final src = File(
      'lib/pages/setting/models/style_settings.dart',
    ).readAsStringSync();
    final start = src.indexOf("title: '纯黑主题'");
    expect(start, isNonNegative, reason: '找不到纯黑主题设置项');
    // 截到本 SwitchModel 的收尾（缩进 2 格的 `),`），不要用「下一个 lib」
    // 这类碰巧的锚点：文件里没有 `lib` 时会整段次优匹配（REVIEW-TH Finding 6）。
    final end = src.indexOf('\n  ),', start);
    expect(end, greaterThan(start), reason: '找不到纯黑开关项的收尾，切片锚点失效');
    final block = src.substring(start, end);

    final onChangedAt = block.indexOf('onChanged: (value) {');
    final rebuildAt = block.indexOf('Get.updateMyAppTheme()');
    expect(onChangedAt, isNonNegative, reason: '纯黑开关缺少 onChanged');
    expect(rebuildAt, isNonNegative, reason: '纯黑开关必须重建主题');

    // 去注释后再比较，避免「`// if (...) 说明` 这类注释」误伤，
    // 同时能拦住 `cond ? Get.updateMyAppTheme() : null` 这类无 `if (` 的等价回退。
    String stripComments(String s) => s.replaceAll(RegExp(r'\s*//[^\n]*'), '');
    final beforeRebuild = stripComments(
      block.substring(onChangedAt + 'onChanged: (value) {'.length, rebuildAt),
    ).trim();
    expect(
      beforeRebuild,
      isEmpty,
      reason: '重建必须是 onChanged 的第一句（不得加条件/三元，亮色下也要重建）',
    );
    expect(
      block.contains("SmartDialog.showToast('纯黑主题仅在深色外观下生效')"),
      isTrue,
      reason: '亮色下需要提示「仅在深色外观下生效」',
    );
  });

  group('dividerColor 参与纯黑派生', () {
    // `ThemeData.dividerColor` 是构造期固化的字段（M3 默认取 colorScheme.outline），
    // `copyWith(colorScheme:)` 不会重算：不显式派生就停在 seed 原色（纯黑下偏亮）。
    test('纯黑下 dividerColor 跟随派生 outlineVariant，且与 base 不同', () {
      buildThemes(pureBlack: false);
      final base = ThemeUtils.darkTheme;
      buildThemes(pureBlack: true);
      final pure = ThemeUtils.darkTheme;

      expect(
        pure.dividerColor,
        isNot(base.dividerColor),
        reason: 'dividerColor 必须真的重算，而不是沿用 copyWith 前的种子值',
      );
      expect(pure.dividerColor, pure.colorScheme.outlineVariant);
      expect(
        pure.dividerColor,
        isNot(Colors.black),
        reason: '分割线不能和 surface 一起压成不可见的 #000',
      );
    });

    test('纯黑 dividerColor 随 seed 变化', () {
      buildThemes(pureBlack: true, customColor: 0);
      final green = ThemeUtils.darkTheme.dividerColor;
      buildThemes(pureBlack: true, customColor: 12);
      final blue = ThemeUtils.darkTheme.dividerColor;

      expect(
        green,
        isNot(blue),
        reason: '分割线必须从当前 seed 派生，不能是与主题无关的固定灰',
      );
    });
  });

  group('回前台刷新动态 palette（可注入）', () {
    test('resumed 且动态取色开：重取成功才重建主题', () async {
      var refreshCalls = 0;
      var themeRebuilds = 0;
      await MyApp.onAppLifecycleState(
        AppLifecycleState.resumed,
        isDynamicColor: () => true,
        refreshPalette: () async {
          refreshCalls++;
          return true;
        },
        applyTheme: () => themeRebuilds++,
      );

      expect(refreshCalls, 1, reason: '回前台必须重取 palette（换壁纸后缓存是旧的）');
      expect(themeRebuilds, 1, reason: '取到 palette 后必须重建主题');
    });

    test('非 resumed / 动态取色关 / 重取失败：不重取或不重建', () async {
      var refreshCalls = 0;
      var themeRebuilds = 0;
      Future<void> drive(
        AppLifecycleState state, {
        bool dynamicColor = true,
        bool paletteOk = true,
      }) => MyApp.onAppLifecycleState(
        state,
        isDynamicColor: () => dynamicColor,
        refreshPalette: () async {
          refreshCalls++;
          return paletteOk;
        },
        applyTheme: () => themeRebuilds++,
      );

      await drive(AppLifecycleState.paused);
      expect(refreshCalls, 0, reason: '只有 resumed 才重取');

      await drive(AppLifecycleState.resumed, dynamicColor: false);
      expect(refreshCalls, 0, reason: '动态取色关时不该打平台通道');

      await drive(AppLifecycleState.resumed, paletteOk: false);
      expect(refreshCalls, 1);
      expect(
        themeRebuilds,
        0,
        reason: '取不到 palette（已被置为 dynamicColor=false）不重建主题',
      );
    });

    test('生产接线：resumed observer 走到注入对象', () {
      final src = File('lib/main.dart').readAsStringSync();
      expect(
        RegExp(
          r'addObserver\(\s*const _DynamicPaletteLifecycleObserver\(\),?\s*\)',
        ).hasMatch(src),
        isTrue,
        reason: '生命周期 observer 必须真的注册到 WidgetsBinding',
      );
      expect(
        RegExp(
          r'didChangeAppLifecycleState\(AppLifecycleState state\)[\s\S]*?MyApp\.onAppLifecycleState\(',
        ).hasMatch(src),
        isTrue,
        reason: 'observer 必须把状态转交给可单测的刷新入口',
      );
      expect(
        RegExp(
          r'onAppLifecycleState\([\s\S]*?refreshPalette: MyApp\.refreshDynamicPalette,[\s\S]*?applyTheme: Get\.updateMyAppTheme,',
        ).hasMatch(src),
        isTrue,
        reason: '生产路径必须与设置页同一刷新/重建入口',
      );
    });
  });

  testWidgets('纯黑 × 动态取色：二级页 Theme.of 拿到纯黑派生的 dividerColor', (
    tester,
  ) async {
    // 动态取色给的是插件算好的 scheme，这里直接用同一条 seed 派生链模拟一份深色
    // 动态 scheme；纯黑只由 Pref.isPureBlackTheme 叠加。
    final dynamicDark = const Color(
      0xFF4285F4,
    ).asColorSchemeSeed(.material, .dark);

    // Hive 写入是真实异步：testWidgets 的 FakeAsync 里直接 await 会挂死，
    // 必须放进 runAsync 让它走真实事件循环（否则写队列悬着，tearDownAll 的
    // Hive.close() 也收不干净）。
    await tester.runAsync(
      () => setting.put(SettingBoxKey.isPureBlackTheme, false),
    );
    final base = ThemeUtils.getThemeData(
      colorScheme: dynamicDark,
      isDynamic: true,
    );
    await tester.runAsync(
      () => setting.put(SettingBoxKey.isPureBlackTheme, true),
    );
    final pureBlack = ThemeUtils.getThemeData(
      colorScheme: dynamicDark,
      isDynamic: true,
    );

    expect(pureBlack.colorScheme.surface, Colors.black);
    expect(pureBlack.brightness, Brightness.dark);

    late Color secondPageDivider;
    await tester.pumpWidget(
      MaterialApp(
        theme: pureBlack,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) {
                  secondPageDivider = Theme.of(context).dividerColor;
                  return const Scaffold();
                },
              ),
            ),
            child: const Text('二级页'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('二级页'));
    // 不用 pumpAndSettle：路由过渡之外任何常驻动画/定时器都会让它无限等。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(secondPageDivider, pureBlack.dividerColor);
    expect(
      secondPageDivider,
      pureBlack.colorScheme.outlineVariant,
      reason: '二级页的分割线必须来自纯黑派生后的 outlineVariant',
    );
    expect(
      secondPageDivider,
      isNot(base.dividerColor),
      reason: '必须与未派生的 seed outline 区分开，否则纯黑下分割线偏亮',
    );
  });
}
