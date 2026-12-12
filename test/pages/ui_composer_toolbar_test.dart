import 'package:piliplusplus/common/widgets/button/toolbar_icon_button.dart';
import 'package:piliplusplus/main.dart';
// 生产 view.dart 走 material_ui 的 FilledButton（非 flutter/material 同名类）。
import 'package:material_ui/material_ui.dart' as mui;
import 'package:piliplusplus/pages/video/reply_new/view.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';

/// UIAUDIT-A A1 / UIAUDIT-B B01：评论输入器工具条（分档收敛）。
///
/// 上游为无 Flexible 的纯 Row ≈ 348 dp。真机（adb 实测 `wm size`
/// 1440x3168 / Override density 768 ⇒ dpr 4.8 ⇒ 硬件逻辑宽 300 dp）：方案 A
/// 之前 `uiScale` 把坐标系除成 300/1.15 ≈ 261 dp，溢出 87 dp（整颗出屏）；
/// 方案 A 之后布局宽就是硬件宽 300 dp（uiScale 只折进 dpr），溢出变 48 dp。
///
/// 修复（分档收敛，用户裁定）：布局宽 < 340 dp 走窄档 —— 图标 36→32、间隙
/// 8→4、公式/转到动态收进更多面板，常驻入口保留表情/图片/@/+ 四个；布局宽
/// ≥ 340 dp 保持原布局。
///
/// 断言矩阵（主要档位 = (300,1.0) 与 (300,1.15)）：
/// - (300,1.0)/(300,1.15)/(320,1.3)：无溢出、「发送」right<=屏宽且 tap 可命中、
///   常驻四入口在、公式/转到动态不在工具条；
/// - (360,1.0)：宽档正对照，6 个入口全在、布局与改前一致；
/// - 同一硬件宽 300 下 1.0/1.15 两档的工具条几何逐位相等（A 的真不变量：
///   uiScale 不参与布局）。
///
/// 阴性对照（nc/b10-ui1-1）：去掉 ComposerToolbarRow 的分档（回到无 Flexible
/// 的裸 Row，6×36 图标 + 8 间隙）→ (300,1.0) RenderFlex overflow，本文件变红。
void main() {
  setUpAll(() {
    // Batch11 M2：ToolbarIconButton → AppMetrics → isCompactLayout 现在读
    // Pref.compactMode；Pref 静态箱首次访问时从 GStorage 取值，必须先注入。
    GStorage.setting = _FakeBox<dynamic>('setting');
    GStorage.video = _FakeBox<dynamic>('video');
    GStorage.localCache = _FakeBox<dynamic>('localCache');
  });

  final enablePublish = true.obs;
  var publishCalls = 0;
  var uiScale = 1.0;

  // 生产（material_ui）FilledButton 类型，避开 flutter/material 同名类。
  Finder filledButtonFinder() =>
      find.byWidgetPredicate((w) => w is mui.FilledButton);

  Widget icon(String tooltip) => ToolbarIconButton(
    tooltip: tooltip,
    selected: false,
    icon: const Icon(Icons.emoji_emotions, size: 22),
    onPressed: () {},
  );

  var currentHardwareWidth = 300.0;

  Widget host() => MaterialApp(
    home: MediaQuery(
      // 与生产 main.dart `_builder` 同一变换：size 不除 uiScale。
      data: MyApp.contentMediaQuery(
        MediaQueryData(
          size: Size(currentHardwareWidth, 800),
          devicePixelRatio: uiScale,
        ),
      ),
      child: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: ComposerToolbarRow(
            mainIcons: [icon('表情'), icon('图片'), icon('@'), icon('更多')],
            extraIcons: [icon('公式'), icon('转到动态')],
            enablePublish: enablePublish,
            onPublish: () => publishCalls++,
          ),
        ),
      ),
    ),
  );

  Future<void> pumpAt(
    WidgetTester tester, {
    required double hardwareWidth,
    required double uiScaleValue,
  }) async {
    uiScale = uiScaleValue;
    currentHardwareWidth = hardwareWidth;
    publishCalls = 0;
    // 物理/逻辑口径：物理表面 = 硬件宽 × uiScale、dpr = uiScale
    // ⇒ 布局宽 = 硬件宽（方案 A：uiScale 不参与布局）。
    tester.view.physicalSize =
        Size(hardwareWidth * uiScaleValue, 800 * uiScaleValue);
    tester.view.devicePixelRatio = uiScaleValue;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(host());
    await tester.pump();
  }

  Future<void> assertNarrow(
    WidgetTester tester, {
    required double hardwareWidth,
    required double uiScaleValue,
  }) async {
    await pumpAt(
      tester,
      hardwareWidth: hardwareWidth,
      uiScaleValue: uiScaleValue,
    );
    final layoutWidth = hardwareWidth;
    final scene =
        '硬件 ${hardwareWidth}dp / uiScale $uiScaleValue（布局宽 '
        '${layoutWidth.toStringAsFixed(1)}dp，窄档）';

    expect(
      tester.takeException(),
      isNull,
      reason: '$scene：不应有 RenderFlex overflow',
    );

    // 常驻入口至少四个：表情/图片/@/更多。
    for (final tooltip in ['表情', '图片', '@', '更多']) {
      expect(
        find.byTooltip(tooltip),
        findsOneWidget,
        reason: '$scene：常驻入口「$tooltip」必须在工具条上',
      );
    }
    // 窄档：公式 / 转到动态 收进更多面板，不在工具条。
    expect(find.byTooltip('公式'), findsNothing, reason: '$scene：窄档「公式」应收进更多面板');
    expect(
      find.byTooltip('转到动态'),
      findsNothing,
      reason: '$scene：窄档「转到动态」应收进更多面板',
    );

    // 「发送」按钮必须整体在屏内且可点。
    final buttonRect = tester.getRect(filledButtonFinder());
    expect(
      buttonRect.right,
      lessThanOrEqualTo(layoutWidth + 0.5),
      reason: '$scene：发送按钮 right=${buttonRect.right} 超出有效宽',
    );
    await tester.tap(filledButtonFinder());
    await tester.pump();
    expect(publishCalls, 1, reason: '$scene：onPublish 应被触发');
  }

  testWidgets('(300, 1.0) 主要档：无溢出、发送可点、四常驻入口、公式/转到动态入面板', (tester) async {
    await assertNarrow(tester, hardwareWidth: 300, uiScaleValue: 1.0);
  });

  testWidgets('(300, 1.15) 主要档（用户真机态）：无溢出、发送可点、四常驻入口', (tester) async {
    await assertNarrow(tester, hardwareWidth: 300, uiScaleValue: 1.15);
  });

  testWidgets('(320, 1.3) 窄档复核：无溢出、发送可点', (tester) async {
    await assertNarrow(tester, hardwareWidth: 320, uiScaleValue: 1.3);
  });

  testWidgets('(360, 1.0) 宽档正对照：6 个入口全在工具条、布局与改前一致', (tester) async {
    await pumpAt(tester, hardwareWidth: 360, uiScaleValue: 1.0);
    expect(
      tester.takeException(),
      isNull,
      reason: '宽档 360：不应有 RenderFlex overflow',
    );
    for (final tooltip in ['表情', '图片', '@', '更多', '公式', '转到动态']) {
      expect(
        find.byTooltip(tooltip),
        findsOneWidget,
        reason: '宽档 360：入口「$tooltip」必须仍在工具条上',
      );
    }
    final buttonRect = tester.getRect(filledButtonFinder());
    expect(
      buttonRect.right,
      lessThanOrEqualTo(360 + 0.5),
      reason: '宽档 360：发送按钮应在屏内',
    );
  });

  testWidgets('同一硬件宽 300：uiScale 1.0 与 1.15 的工具条几何逐位相等', (tester) async {
    Future<(Rect, int, int)> measure(double uiScaleValue) async {
      await pumpAt(tester, hardwareWidth: 300, uiScaleValue: uiScaleValue);
      expect(
        tester.takeException(),
        isNull,
        reason: 'uiScale $uiScaleValue：工具条不应溢出',
      );
      return (
        tester.getRect(filledButtonFinder()),
        find.byTooltip('表情').evaluate().length,
        find.byTooltip('公式').evaluate().length,
      );
    }

    final at10 = await measure(1.0);
    final at115 = await measure(1.15);
    expect(
      at115,
      at10,
      reason: 'uiScale 不得影响工具条布局（方案 A）：$at10 vs $at115',
    );
  });
}

/// 只实现读路径用到的 `Box` API；其余成员直接炸。
class _FakeBox<T> implements Box<T> {
  _FakeBox(this.name);

  @override
  final String name;

  final Map<dynamic, T> data = {};

  @override
  bool containsKey(dynamic key) => data.containsKey(key);

  @override
  T? get(dynamic key, {T? defaultValue}) =>
      data.containsKey(key) ? data[key] : defaultValue;

  @override
  Future<void> put(dynamic key, T value) async {
    data[key] = value;
  }

  @override
  Future<void> delete(dynamic key) async {
    data.remove(key);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('_FakeBox.${invocation.memberName} 未实现');
}
