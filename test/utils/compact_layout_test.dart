import 'package:PiliPlus/main.dart' show MyApp;
import 'package:PiliPlus/utils/compact_layout.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// Batch11 M2：`isCompactLayout` 现在先读 `Pref.compactMode`（三态强制档），
/// 所以测试进程必须先注入假箱，再走自动档判定（箱内无 key ⇒ null ⇒ 自动）。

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
  setUpAll(() {
    // Pref 静态箱首次访问时从 GStorage 取值；不注入会在读 compactMode 时炸。
    GStorage.setting = FakeBox<dynamic>('setting');
    GStorage.video = FakeBox<dynamic>('video');
    GStorage.localCache = FakeBox<dynamic>('localCache');
  });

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
