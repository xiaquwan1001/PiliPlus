import 'dart:math' show pow;

import 'package:flutter/widgets.dart' show BuildContext, MediaQuery;

const unitArr = ['B', 'K', 'M', 'G', 'T', 'P'];

extension ImageExtension on num {
  int? cacheSize(BuildContext context) {
    if (this == 0) {
      return null;
    }
    return (this * MediaQuery.devicePixelRatioOf(context)).round();
  }

  String get formatSize {
    var value = this;
    int index = 0;
    while (value >= 1024) {
      index++;
      value = value / 1024;
      if (index == unitArr.length - 1) break;
    }
    return '${value.toStringAsFixed(2)}${unitArr[index]}';
  }
}

extension IntExt on int? {
  /// 可空计数器用的 null 透传加减：`int? n; n + 1` 得到 `null` 而不是报错。
  ///
  /// 调用点写成普通运算符（`_total -= 1`、`item.wishCount++`），所以 grep
  /// `IntExt` 只能找到本定义 —— **不是死代码**：删了它 `lib/pages/blacklist/
  /// controller.dart:54` 的 `_total -= 1`（`int? _total`）会直接编译失败。
  int? operator +(int other) => this == null ? null : this! + other;
  int? operator -(int other) => this == null ? null : this! - other;
}

extension DoubleExt on double {
  double toPrecision(int fractionDigits) {
    final mod = pow(10, fractionDigits).toDouble();
    return (this * mod).roundToDouble() / mod;
  }

  bool equals(double other, [double epsilon = 1e-10]) =>
      (this - other).abs() < epsilon;

  double lerp(double a, double b) {
    assert(
      a.isFinite,
      'Cannot interpolate between finite and non-finite values',
    );
    assert(
      b.isFinite,
      'Cannot interpolate between finite and non-finite values',
    );
    assert(isFinite, 't must be finite when interpolating between values');
    return a * (1.0 - this) + b * this;
  }
}
