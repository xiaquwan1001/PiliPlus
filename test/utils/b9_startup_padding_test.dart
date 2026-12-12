import 'package:piliplusplus/main.dart' show MyApp, systemBarPaddingHold;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 全屏安全区 override 与缩放分支的量纲（Batch9 F3-08）。
///
/// 口径：
/// - 隐藏系统栏期间沿用旧安全区的全局值是**引用计数令牌**：谁 hold 谁 release，
///   交叉打开时先 release 的不会清掉还在用的值；
/// - 缩放/非缩放两个分支都从同一个「真实逻辑像素」来源取 padding，只在缩放分支
///   换算一次。
///
/// 阴性对照（改回旧实现 → 本文件变红）：
/// - `systemBarPaddingHold` 换回 `EdgeInsets? tmpPadding` 单值 + 无条件置 null：
///   第 1 组「先 release 的那个不清空」红；
/// - `scaledMediaQuery` 把 barPadding 直接塞进缩放分支（旧 `tmpPadding` 写法）：
///   第 2 组「1.5 倍缩放下 padding 同样除以 1.5」红。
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

  group('缩放/非缩放分支的 padding 同源（F3-08）', () {
    const base = MediaQueryData(
      size: Size(400, 800),
      padding: EdgeInsets.only(top: 24, bottom: 12),
      viewPadding: EdgeInsets.only(top: 24, bottom: 16),
      viewInsets: EdgeInsets.only(bottom: 40),
      devicePixelRatio: 3,
    );

    test('uiScale == 1 时 override 原样使用', () {
      const barPadding = EdgeInsets.only(top: 30);
      final scaled = MyApp.scaledMediaQuery(base, 1.0, barPadding: barPadding);
      expect(scaled.padding, barPadding);
      expect(scaled.viewPadding, barPadding);
      expect(scaled.size, base.size);
      expect(scaled.viewInsets, base.viewInsets);
      expect(scaled.devicePixelRatio, base.devicePixelRatio);
    });

    test('uiScale != 1 时 override 与 base.padding 走同一个换算', () {
      const barPadding = EdgeInsets.only(top: 30, bottom: 18);
      const uiScale = 1.5;
      final withOverride = MyApp.scaledMediaQuery(
        base,
        uiScale,
        barPadding: barPadding,
      );
      expect(withOverride.padding, barPadding / uiScale);
      expect(withOverride.viewPadding, barPadding / uiScale);
      // 旧写法把 barPadding 直接塞进缩放分支：这条会红。
      expect(withOverride.padding, isNot(barPadding));

      final withoutOverride = MyApp.scaledMediaQuery(base, uiScale);
      expect(withoutOverride.padding, base.padding / uiScale);
      expect(withoutOverride.viewPadding, base.viewPadding / uiScale);
      expect(withoutOverride.size, base.size / uiScale);
      expect(withoutOverride.viewInsets, base.viewInsets / uiScale);
      expect(withoutOverride.devicePixelRatio, base.devicePixelRatio * uiScale);
    });

    test('textScaler 两个分支都替换', () {
      const textScaler = TextScaler.linear(1.2);
      expect(
        MyApp.scaledMediaQuery(base, 1.0, textScaler: textScaler).textScaler,
        textScaler,
      );
      expect(
        MyApp.scaledMediaQuery(base, 2.0, textScaler: textScaler).textScaler,
        textScaler,
      );
    });
  });
}
