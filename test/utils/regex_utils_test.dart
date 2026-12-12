import 'package:PiliPlus/utils/regex_utils.dart';
import 'package:flutter_test/flutter_test.dart';

/// 关键词过滤正则构建的恶样本：用户在设置里填什么都不得抛 FormatException。
void main() {
  group('buildFilterRegExp 空语义', () {
    test('空串返回 RegExp(\'\')，pattern.isEmpty 判定照旧', () {
      final re = buildFilterRegExp('');
      expect(re.pattern, isEmpty);
      expect(re.pattern.isEmpty, isTrue);
    });

    test('全空白返回 RegExp(\'\')', () {
      expect(buildFilterRegExp('   \t\n ').pattern, isEmpty);
    });
  });

  group('buildFilterRegExp 合法正则行为不变', () {
    test('普通交替词正常匹配', () {
      final re = buildFilterRegExp('尝试|测试');
      expect(re.hasMatch('我要尝试一下'), isTrue);
      expect(re.hasMatch('什么都没有'), isFalse);
    });

    test('(?i) 内联标志保留', () {
      final re = buildFilterRegExp('(?i)AbC');
      expect(re.hasMatch('xxabcxx'), isTrue);
    });

    test('字符类正常工作', () {
      final re = buildFilterRegExp('[0-9]+集');
      expect(re.hasMatch('第12集'), isTrue);
      expect(re.hasMatch('第x集'), isFalse);
    });

    test('合法正则不走字面量回退', () {
      expect(isFilterPatternValid('尝试|[a-z]+'), isTrue);
    });
  });

  group('buildFilterRegExp 恶样本：非法模式不抛且回退字面量', () {
    test('模式 `[` 不抛且按字面量命中 `a[b`', () {
      final re = buildFilterRegExp('[');
      expect(re.hasMatch('a[b'), isTrue);
      expect(re.hasMatch('abc'), isFalse);
    });

    test(r'模式 `(?<x` 不抛且按字面量命中 `1(?<x2`', () {
      final re = buildFilterRegExp('(?<x');
      expect(re.hasMatch(r'1(?<x2'), isTrue);
      expect(re.hasMatch('nothing'), isFalse);
    });

    test(r'模式 `\` 不抛且按字面量命中反斜杠', () {
      final re = buildFilterRegExp(r'\');
      expect(re.hasMatch(r'a\b'), isTrue);
      expect(re.hasMatch('ab'), isFalse);
    });

    test('模式 `a|`（尾空段）不抛且回退后只剩 `a`', () {
      final re = buildFilterRegExp('a|');
      expect(re.hasMatch('xa'), isTrue);
      expect(re.hasMatch('xb'), isFalse);
    });

    test('模式 `(|)` 不抛且回退后空段全丢（不匹配一切）', () {
      final re = buildFilterRegExp('(|)');
      // 段 `(` 与 `)` 均非空，转义后为字面量括号
      expect(re.hasMatch('f(x)'), isTrue);
      expect(re.hasMatch('abc'), isFalse);
    });

    test('超长串不抛（10000 段 x 100 字符）', () {
      final raw = List.generate(10000, (i) => '词$i' * 10).join('|');
      final re = buildFilterRegExp(raw);
      expect(re.hasMatch('好词9999呀'), isTrue);
    });

    test('恶样本均被判定为非法', () {
      for (final bad in ['[', '(?<x', r'\', 'a|', '(|)', '(?i', '(']) {
        expect(isFilterPatternValid(bad), isFalse, reason: '模式: $bad');
      }
    });

    test('回退模式经 isFilterPatternValid 可判定为非法', () {
      expect(isFilterPatternValid('['), isFalse);
    });
  });
}
