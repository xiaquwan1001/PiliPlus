import 'package:piliplusplus/main.dart' show MyApp, systemBarPaddingHold;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 全屏安全区 override 与内容层 MediaQuery 的量纲（Batch9 F3-08 / Batch15 收口）。
///
/// 口径：
/// - 隐藏系统栏期间沿用旧安全区的全局值是**引用计数令牌**：谁 hold 谁 release，
///   交叉打开时先 release 的不会清掉还在用的值；
/// - 方案 A 之后 `uiScale` 不再进布局约束（`MyApp.scaledMediaQuery` 已删除），
///   内容层只覆盖 `textScaler` 与 `padding`，`size`/`viewInsets`/`devicePixelRatio`
///   一律原样透传。
///
/// 阴性对照（改回旧实现 → 本文件变红）：
/// - `systemBarPaddingHold` 换回 `EdgeInsets? tmpPadding` 单值 + 无条件置 null：
///   第 1 组「先 release 的那个不清空」红；
/// - `contentMediaQuery` 再除 `size`（旧 `scaledMediaQuery` 语义）：
///   第 2 组「size/dpr 原样」与「barPadding 不换算」红。
void main() {
  group('安全区 override 是引用计数令牌（F3-08）', () {
    test('交叉 hold：先 release 的不清空后者的值', () {
      const first = EdgeInsets.only(top: 24);
      const second = EdgeInsets.only(top: 48, bottom: 16);
      expect(systemBarPaddingHold.value, isNull);

      final releaseFirst = systemBarPaddingHold.hold(first);
      expect(systemBarPaddingHold.value, first);
      expect(systemBarPaddingHold.holdCount, 1);

      final releaseSecond = systemBarPaddingHold.hold(second);
      expect(systemBarPaddingHold.value, second);
      expect(systemBarPaddingHold.holdCount, 2);

      // 第一个查看器先完成：后者的安全区必须还在（旧实现的 bug 点）。
      releaseFirst();
      expect(systemBarPaddingHold.value, second);
      expect(systemBarPaddingHold.holdCount, 1);

      // release 幂等：重复调用不会把计数减成负数、也不会清掉别人的值。
      releaseFirst();
      expect(systemBarPaddingHold.value, second);
      expect(systemBarPaddingHold.holdCount, 1);

      releaseSecond();
      expect(systemBarPaddingHold.value, isNull);
      expect(systemBarPaddingHold.holdCount, 0);
    });
  });

  group('内容层 MediaQuery 只改 textScaler/padding（方案 A）', () {
    const base = MediaQueryData(
      size: Size(400, 800),
      padding: EdgeInsets.only(top: 24, bottom: 12),
      viewPadding: EdgeInsets.only(top: 24, bottom: 16),
      viewInsets: EdgeInsets.only(bottom: 40),
      devicePixelRatio: 3,
    );

    test('size/viewInsets/devicePixelRatio 原样透传', () {
      const barPadding = EdgeInsets.only(top: 30);
      final content = MyApp.contentMediaQuery(base, barPadding: barPadding);
      expect(content.size, base.size);
      expect(content.viewInsets, base.viewInsets);
      expect(content.devicePixelRatio, base.devicePixelRatio);
    });

    test('barPadding 同时覆盖 padding 与 viewPadding，不做任何换算', () {
      const barPadding = EdgeInsets.only(top: 30, bottom: 18);
      final content = MyApp.contentMediaQuery(base, barPadding: barPadding);
      expect(content.padding, barPadding);
      expect(content.viewPadding, barPadding);
    });

    test('不传 barPadding 时保留 base 的安全区', () {
      final content = MyApp.contentMediaQuery(base);
      expect(content.padding, base.padding);
      expect(content.viewPadding, base.viewPadding);
    });

    test('textScaler 被覆盖（与 uiScale 无关）', () {
      const textScaler = TextScaler.linear(1.2);
      expect(
        MyApp.contentMediaQuery(base, textScaler: textScaler).textScaler,
        textScaler,
      );
    });
  });
}
