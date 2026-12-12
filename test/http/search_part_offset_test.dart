import 'package:piliplusplus/http/search.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SearchHttp.indexForPart（B4-16 ab2c 越界不回落第一 P）', () {
    test('合法 part 映射为 part-1（正对照）', () {
      expect(SearchHttp.indexForPart(1, 5), 0);
      expect(SearchHttp.indexForPart(3, 5), 2);
      expect(SearchHttp.indexForPart(5, 5), 4);
    });

    test('part == null 未指定分P，默认第一个（语义不变）', () {
      expect(SearchHttp.indexForPart(null, 5), 0);
      expect(SearchHttp.indexForPart(null, 1), 0);
    });

    test('part <= 0 返回 null，不再走 getOrNull(-1) 回落', () {
      expect(SearchHttp.indexForPart(0, 5), isNull);
      expect(SearchHttp.indexForPart(-1, 5), isNull);
    });

    test('part 越界返回 null，不回落第一 P', () {
      expect(SearchHttp.indexForPart(6, 5), isNull);
      expect(SearchHttp.indexForPart(100, 5), isNull);
    });

    test('空列表：任何 part 都返回 null（含 part == null）', () {
      expect(SearchHttp.indexForPart(null, 0), isNull);
      expect(SearchHttp.indexForPart(1, 0), isNull);
    });
  });
}
