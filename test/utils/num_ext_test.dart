// B3-12：`IntExt`（`int?` 的 `operator +` / `-`）不是死代码，语义要钉死。
//
// triage 曾按 `rg IntExt` 判它「无引用」——但它是扩展运算符，调用点写成普通
// `_total -= 1` / `item.wishCount++`（`lib/pages/blacklist/controller.dart:54`
// 的 `int? _total`），grep 名字找不到。删掉它那类代码直接编译失败（本批实测过）。
//
// 所以本文件钉两件事：
// 1. 行为：`int?` 的 `+` / `-` 必须是「null 透传」，非 null 时等同内置算术；
// 2. 契约：文件里保留说明用途的注释（防下一次被误当死代码删掉），
//    同时同文件真正在用的 `DoubleExt` 不被连坐。

import 'dart:io';

import 'package:piliplusplus/utils/extension/num_ext.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('IntExt 行为（null 透传）', () {
    test('null 参与加减仍为 null，不抛', () {
      int? nil;
      expect(nil + 1, isNull);
      expect(nil - 1, isNull);
    });

    test('非 null 时等同内置算术（含负数与自减）', () {
      int? n = 10;
      expect(n + 5, 15);
      expect(n - 5, 5);
      n -= 1;
      expect(n, 9, reason: '`_total -= 1` 这类写法依赖它');
    });
  });

  group('源码契约', () {
    final source = File(
      'lib/utils/extension/num_ext.dart',
    ).readAsStringSync();

    test('IntExt 仍在，且注释写明了用途（不是死代码）', () {
      expect(source.contains('extension IntExt on int?'), isTrue);
      expect(source.contains('operator +'), isTrue);
      expect(source.contains('operator -'), isTrue);
      expect(
        source.contains('不是死代码'),
        isTrue,
        reason: '下一次按 grep IntExt 判死代码之前，先看到这段说明',
      );
    });

    test('同文件的 ImageExtension / DoubleExt 没被连坐', () {
      expect(source.contains('extension ImageExtension on num'), isTrue);
      expect(source.contains('extension DoubleExt on double'), isTrue);
    });
  });

  group('DoubleExt 行为', () {
    test('toPrecision 四舍五入到指定小数位', () {
      expect(1.23456.toPrecision(2), 1.23);
      expect(1.23556.toPrecision(3), 1.236);
      expect(0.5.toPrecision(0), 1);
    });

    test('equals 用 epsilon 比较浮点', () {
      expect(0.1.equals(0.1000000001), isTrue);
      expect((0.1 + 0.2).equals(0.3), isTrue);
      expect(0.1.equals(0.2), isFalse);
    });
  });
}
