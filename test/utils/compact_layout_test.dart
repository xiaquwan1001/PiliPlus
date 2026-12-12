import 'package:piliplusplus/main.dart' show MyApp;
import 'package:piliplusplus/utils/compact_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 紧凑布局判据（Batch10 L-scale）：有效宽 < 320 dp 走紧凑档。
///
/// 「有效宽」= 硬件逻辑宽 ÷ uiScale，`MyApp.scaledMediaQuery` 已把 size 除过
/// uiScale，所以用 `MediaQuery(data: scaledMediaQuery(...))` 构造真实缩放场景，
/// 参照 `b9_startup_padding_test.dart` 的做法。
///
/// 矩阵口径：300 dp × 1.15 ≈ 261 dp 必须紧凑；360 dp × 1.0 = 360 dp 正常；
/// 边界 320 取 `<`（320 本身算正常档）。
///
/// 阴性对照（改回旧实现 → 本文件变红）：
/// - `isCompactLayout` 改成 `width < 0`（永不紧凑）：前两组「261/300 ⇒ true」红。
void main() {
  // 在 widget 树里读一次 isCompactLayout，覆盖真实 MediaQuery 读取路径。
  Future<bool> readIsCompact(
    WidgetTester tester,
    MediaQueryData scaled,
  ) async {
    late bool result;
    await tester.pumpWidget(
      MediaQuery(
        data: scaled,
        child: Builder(
          builder: (context) {
            result = isCompactLayout(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    return result;
  }

  group('compact 边界（有效宽 = size.width，已除过 uiScale）', () {
    testWidgets('硬件 300 dp × 1.15 ⇒ 有效宽 ≈261 dp ⇒ 紧凑', (tester) async {
      const base = MediaQueryData(size: Size(300, 700));
      final scaled = MyApp.scaledMediaQuery(base, 1.15);
      expect(scaled.size.width, closeTo(261, 0.5));
      expect(await readIsCompact(tester, scaled), isTrue);
    });

    testWidgets('硬件 300 dp × 1.0 ⇒ 300 dp ⇒ 紧凑', (tester) async {
      const base = MediaQueryData(size: Size(300, 700));
      final scaled = MyApp.scaledMediaQuery(base, 1.0);
      expect(scaled.size.width, 300);
      expect(await readIsCompact(tester, scaled), isTrue);
    });

    testWidgets('有效宽 320 dp ⇒ 正常档（边界取 <）', (tester) async {
      const base = MediaQueryData(size: Size(320, 700));
      final scaled = MyApp.scaledMediaQuery(base, 1.0);
      expect(scaled.size.width, compactWidthThreshold);
      expect(await readIsCompact(tester, scaled), isFalse);
    });

    testWidgets('硬件 360 dp × 1.0 ⇒ 360 dp ⇒ 正常档', (tester) async {
      const base = MediaQueryData(size: Size(360, 800));
      final scaled = MyApp.scaledMediaQuery(base, 1.0);
      expect(scaled.size.width, 360);
      expect(await readIsCompact(tester, scaled), isFalse);
    });

    test('compactWidthThreshold 常量即矩阵口径值', () {
      expect(compactWidthThreshold, 320.0);
    });
  });
}
