import 'package:piliplusplus/http/error_msg.dart';
import 'package:flutter_test/flutter_test.dart';

/// B4-03：`apiError(res.data)` —— 245 处 `Error(res.data['message'])` 的统一收口。
///
/// 判别力要求（不许自证）：
/// 1. 码表命中的码必须用**码表文案**，而不是服务端那句不可读的 message；
/// 2. `code` 必须真的带到 `Error.code`（页面要按码分支）；
/// 3. 异常形态（空 body / 非 Map / 字符串码）必须降级，不许抛 TypeError。
void main() {
  group('apiError 码表与 code 通道', () {
    test('-352 风控：用码表文案，且 code 带出', () {
      final err = apiError({'code': -352, 'message': '服务端那句模糊的话'});
      expect(err.code, -352);
      expect(err.errMsg, errorMsg[-352]);
      expect(err.errMsg, isNot('服务端那句模糊的话'));
    });

    test('-101 未登录 / -509 限流：各用各的文案', () {
      expect(apiError({'code': -101}).errMsg, errorMsg[-101]);
      expect(apiError({'code': -509}).errMsg, errorMsg[-509]);
      expect(
        apiError({'code': -101}).errMsg,
        isNot(apiError({'code': -509}).errMsg),
        reason: '两个码不能折叠成同一句话（旧写法就是这样丢码的）',
      );
    });

    test('字符串码（老 PHP 接口）也认', () {
      final err = apiError({'code': '-412'});
      expect(err.code, -412);
      expect(err.errMsg, errorMsg[-412]);
    });

    test('码表未命中：回退服务端 message，code 仍带出', () {
      final err = apiError({'code': 12002, 'message': '评论已删除'});
      expect(err.code, 12002);
      expect(err.errMsg, '评论已删除');
      expect(errorMsg.containsKey(12002), isFalse, reason: '这条必须是「码表未命中」路径');
    });

    test('缺 message 且码表未命中：errMsg 为 null（不抛）', () {
      final err = apiError({'code': 7});
      expect(err.code, 7);
      expect(err.errMsg, isNull);
    });
  });

  group('apiError 异常形态降级', () {
    test('非 Map body（字符串/null/列表）不抛 TypeError', () {
      for (final body in <dynamic>[
        'oops',
        null,
        12,
        <dynamic>[1, 2],
      ]) {
        expect(() => apiError(body), returnsNormally, reason: '$body');
        final err = apiError(body);
        expect(err.code, isNull, reason: '$body');
        expect(err.errMsg, isNull, reason: '$body');
      }
    });

    test('空 Map 与空字符串 message 都降级为空', () {
      expect(apiError(const <String, dynamic>{}).errMsg, isNull);
      expect(apiError({'code': 1, 'message': ''}).errMsg, isNull);
    });

    test('num 形态的 code（double）取整', () {
      final err = apiError({'code': -352.0});
      expect(err.code, -352);
      expect(err.errMsg, errorMsg[-352]);
    });
  });

  group('errorMessage 边界（与码表共用同一张表）', () {
    test('5xx 区间给带状态码的文案，600 以上不编造', () {
      expect(errorMessage(500), contains('500'));
      expect(errorMessage(599), contains('599'));
      expect(errorMessage(600), isNull);
    });

    test('0 / 正常码返回 null，由调用方决定默认文案', () {
      for (final code in [null, 0, 200]) {
        expect(errorMessage(code), isNull, reason: '$code');
      }
    });
  });
}
