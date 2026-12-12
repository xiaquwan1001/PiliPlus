import 'dart:io';

import 'package:PiliPlus/common/style/app_metrics.dart';
import 'package:PiliPlus/common/widgets/button/toolbar_icon_button.dart';
import 'package:PiliPlus/main.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// Batch11 M1 —— 交互层与缩放解耦的门禁基线。
///
/// 用户裁定：交互控件不随 `uiScale` 变化。`uiScale` 是 binding 层全局 dpr
/// 变换（`main.dart` 的 `MyApp.scaledMediaQuery`），若交互控件仍写死 36 dp，
/// 300 dp 机（缩放 1.0）溢出 48 dp、261 dp（1.15）溢出 87 dp。方案 B：
/// 间距/图标/图标按钮改成按紧凑档取值的 token（`AppMetrics`），触控靶
/// `targetMin = 48` 只作用在**竖向**（宽度取 token，见 AppMetrics 注释）。
///
/// 阴性对照（本 lane 另跑）：
/// - nc/b11-m1-1：`iconButton` 恒返 36 不分档 → 紧凑档断言（== 32）变红；
/// - nc/b11-m1-2：`AppMetrics` 读 `Pref.uiScale` 参与计算 → 源码层断言变红，
///   且三档尺寸可能不再逐位相等。
void main() {
  setUpAll(() {
    // Batch11 M2：AppMetrics.isCompactLayout 复用 compact_layout（先读
    // Pref.compactMode）；Pref 静态箱首次访问时从 GStorage 取值，必须先注入。
    GStorage.setting = FakeBox<dynamic>('setting');
    GStorage.video = FakeBox<dynamic>('video');
    GStorage.localCache = FakeBox<dynamic>('localCache');
  });

  testWidgets(
    'ToolbarIconButton 尺寸在 (300,1.0)/(300,1.15)/(300,1.5) 三档逐位相等',
    (tester) async {
      final widths = <double>[];
      for (final uiScale in <double>[1.0, 1.15, 1.5]) {
        await tester.pumpAtScale(
          hardwareWidth: 300,
          uiScale: uiScale,
          child: ToolbarIconButton(
            onPressed: () {},
            selected: false,
            icon: const Icon(Icons.play_arrow),
          ),
        );
        widths.add(tester.getSize(find.byType(ToolbarIconButton)).width);
      }
      expect(widths[0] == widths[1] && widths[1] == widths[2], isTrue,
          reason: '交互控件不随 uiScale 变化，实测 $widths');
    },
  );

  testWidgets('触控靶 ≥ 48（compact 与 normal 两档）', (tester) async {
    for (final entry in <(double, double)>[(300, 1.15), (360, 1.0)]) {
      await tester.pumpAtScale(
        hardwareWidth: entry.$1,
        uiScale: entry.$2,
        child: ToolbarIconButton(
          onPressed: () {},
          selected: false,
          icon: const Icon(Icons.play_arrow),
        ),
      );
      final size = tester.getSize(find.byType(ToolbarIconButton));
      // 竖向触控靶恒为 48；横向取 token（36/32）——一行 6 图标在 300 dp 屏上
      // 不可能每个都占 48 宽（实测会让工具条 +60 px 溢出）。
      expect(size.height, greaterThanOrEqualTo(AppMetrics.targetMin),
          reason: '($entry) 可点区域高度 ${size.height} < targetMin');
      expect(size.width, AppMetrics.iconButton(tester.element(find.byType(ToolbarIconButton))),
          reason: '($entry) 横向占位应等于 token 宽（不撑到 48）');
    }
  });

  testWidgets('紧凑档确实更紧：(300,1.15) iconButton==32，(360,1.0)==36',
      (tester) async {
    double? compactValue;
    await tester.pumpAtScale(
      hardwareWidth: 300,
      uiScale: 1.15,
      child: Builder(
        builder: (context) {
          compactValue = AppMetrics.iconButton(context);
          return const SizedBox.shrink();
        },
      ),
    );
    expect(compactValue, 32.0, reason: '有效宽 300/1.15≈261 属紧凑档');

    double? normalValue;
    await tester.pumpAtScale(
      hardwareWidth: 360,
      uiScale: 1.0,
      child: Builder(
        builder: (context) {
          normalValue = AppMetrics.iconButton(context);
          return const SizedBox.shrink();
        },
      ),
    );
    expect(normalValue, 36.0);
  });

  testWidgets('ToolbarIconButton 视觉尺寸在紧凑档取 32', (tester) async {
    await tester.pumpAtScale(
      hardwareWidth: 300,
      uiScale: 1.15,
      child: ToolbarIconButton(
        onPressed: () {},
        selected: false,
        icon: const Icon(Icons.play_arrow),
      ),
    );
    expect(
      find.byWidgetPredicate((w) => w is SizedBox && w.width == 32.0),
      findsOneWidget,
      reason: '紧凑档视觉尺寸应为 AppMetrics.iconButton = 32（触控靶另由外层保底）',
    );
  });

  test('源码层断言：app_metrics.dart 不读 uiScale（交互层与缩放解耦）', () {
    final src = File('lib/common/style/app_metrics.dart').readAsStringSync();
    expect(src.contains('uiScale'), isFalse,
        reason: 'AppMetrics 不得读取 Pref.uiScale（用户裁定：交互控件不随缩放变化）');
    expect(src.contains('Pref'), isFalse);
  });

  test('源码层断言：toolbar_icon_button.dart 不再写死字面量 36', () {
    final src =
        File('lib/common/widgets/button/toolbar_icon_button.dart')
            .readAsStringSync();
    expect(RegExp(r'\b36\b').hasMatch(src), isFalse,
        reason: '图标按钮尺寸应读 AppMetrics.iconButton，不得保留字面量 36');
  });
}

/// 只实现读路径用到的 `Box` API；其余成员直接炸。
class FakeBox<T> implements Box<T> {
  FakeBox(this.name);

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
      throw UnimplementedError('FakeBox.${invocation.memberName} 未实现');
}

extension _PumpAtScale on WidgetTester {
  /// 模拟一档「硬件宽 + 界面缩放」，参照 `test/pages/ui_fit_ui2_test.dart`：
  /// dpr 固定 1，物理宽直接设为有效宽，MediaQuery 用生产同一函数
  /// [MyApp.scaledMediaQuery] 换算，保证布局约束与组件读数一致。
  Future<void> pumpAtScale({
    required double hardwareWidth,
    required double uiScale,
    required Widget child,
  }) async {
    final effectiveWidth = hardwareWidth / uiScale;
    view.physicalSize = Size(effectiveWidth, 600);
    view.devicePixelRatio = 1.0;
    addTearDown(view.reset);
    final scaled = MyApp.scaledMediaQuery(
      MediaQueryData(
        size: Size(hardwareWidth, 600),
        devicePixelRatio: 1.0,
      ),
      uiScale,
    );
    await pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: scaled,
          child: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: child,
            ),
          ),
        ),
      ),
    );
    await pump();
  }
}
