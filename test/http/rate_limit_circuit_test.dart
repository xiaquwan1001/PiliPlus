import 'package:piliplusplus/http/error_msg.dart';
import 'package:piliplusplus/http/retry_interceptor.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'scripted_adapter.dart';

/// 冻结时钟：熔断窗口永不自然过期，断言才能确定。
final _frozen = DateTime(2026, 1, 1, 12);

Dio _dioWithGate(
  ScriptedAdapter adapter,
  RateLimitGate gate, {
  int retryCount = 2,
  int retryDelayMs = 10,
}) {
  final dio = Dio(BaseOptions(baseUrl: 'https://example.invalid'))
    ..httpClientAdapter = adapter;
  dio.interceptors.add(
    RetryInterceptor(
      dio,
      retryCount,
      retryDelayMs,
      rateLimitGate: gate,
    ),
  );
  return dio;
}

/// 断言 429 的统一文案：熔断内失败与真实 429 必须是同一句。
Matcher _isHttp429() => isA<DioException>().having(
  (e) => e.response?.statusCode,
  'statusCode',
  429,
);

Matcher _isRateLimited() => isA<DioException>()
    .having((e) => e.response?.statusCode, 'statusCode', 429)
    .having(
      (e) => (e.response?.data as Map)['message'],
      'message',
      rateLimitMessage,
    );

void main() {
  group('RateLimitGate', () {
    test('只有一个请求能占用退避窗口，窗口过期后放行', () {
      var now = DateTime(2026, 1, 1);
      final gate = RateLimitGate(clock: () => now);

      expect(gate.isOpen, isFalse);
      expect(gate.tryEnter(const Duration(seconds: 3)), isTrue);
      expect(gate.isOpen, isTrue);
      expect(gate.remaining, const Duration(seconds: 3));

      // 第二条并发请求：拿不到名额，调用方必须立即失败。
      expect(gate.tryEnter(const Duration(seconds: 3)), isFalse);
      expect(gate.remaining, const Duration(seconds: 3));

      now = now.add(const Duration(seconds: 2));
      expect(gate.remaining, const Duration(seconds: 1));

      now = now.add(const Duration(seconds: 2));
      expect(gate.isOpen, isFalse);
      expect(gate.remaining, Duration.zero);
      expect(gate.tryEnter(const Duration(seconds: 3)), isTrue);
    });

    test('零退避不构成熔断', () {
      final gate = RateLimitGate(clock: () => _frozen);
      expect(gate.tryEnter(Duration.zero), isTrue);
      expect(gate.isOpen, isFalse);
      expect(gate.tryEnter(const Duration(seconds: 1)), isTrue);
    });

    test('reset 立即关闸', () {
      final gate = RateLimitGate(clock: () => _frozen);
      gate.tryEnter(const Duration(seconds: 5));
      expect(gate.isOpen, isTrue);
      gate.reset();
      expect(gate.isOpen, isFalse);
    });
  });

  group('跨请求 429 熔断', () {
    test('写操作 429 不重试也不开闸，随后的读请求照常发出', () async {
      final adapter = ScriptedAdapter(
        (_, call) => call == 1
            ? ResponseBody.fromString(
                '{"code": -429, "message": "too many"}',
                429,
                headers: {
                  Headers.contentTypeHeader: [Headers.jsonContentType],
                  'retry-after': ['30'],
                },
              )
            : jsonBody({'code': 0, 'data': 'ok'}, 200),
      );
      final gate = RateLimitGate(clock: () => _frozen);
      final dio = _dioWithGate(adapter, gate);

      // 真实 429 保留服务端 body，只改重试行为。
      await expectLater(
        dio.post<dynamic>('/api', data: {'a': 1}),
        throwsA(_isHttp429()),
      );
      expect(adapter.calls, 1, reason: '写操作不得重试');
      expect(gate.isOpen, isFalse, reason: '不安排重试就不得开闸');

      // 写操作 429 不能把全 App 拉黑：紧随的读请求必须真的发出去。
      final res = await dio.get<dynamic>('/api');
      expect(res.statusCode, 200);
      expect(adapter.calls, 2, reason: '读请求不得被本地熔断拦掉');
    });

    test('重试用尽的 429 也不开闸', () async {
      final adapter = ScriptedAdapter(
        (_, _) => jsonBody({'code': -429}, 429),
      );
      final gate = RateLimitGate(clock: () => _frozen);
      final dio = _dioWithGate(adapter, gate, retryCount: 0);

      await expectLater(dio.get<dynamic>('/api'), throwsA(_isHttp429()));
      expect(adapter.calls, 1);
      expect(gate.isOpen, isFalse, reason: '不排重试就不得开闸');
    });

    test('一条在退避时，另一条 429 不排队第二条退避', () async {
      final adapter = ScriptedAdapter(
        (_, _) => jsonBody({'code': -429}, 429),
      );
      final gate = RateLimitGate(clock: () => _frozen);
      final dio = _dioWithGate(adapter, gate);

      final token = CancelToken();
      final first = dio.get<dynamic>('/api', cancelToken: token);
      final firstExpectation = expectLater(
        first,
        throwsA(isA<DioException>()),
      );
      final interceptor = retryInterceptorOf(dio);
      for (var waited = 0; interceptor.pendingRetries == 0; waited += 2) {
        expect(waited, lessThan(200), reason: '第一条请求没有进入退避');
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      expect(interceptor.pendingRetries, 1);
      expect(gate.isOpen, isTrue, reason: 'GET 429 必须单飞退避');
      token.cancel('test');
      await firstExpectation;
      // 取消是异步落地的：等一拍再断言挂起的 Timer 已清掉。
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(interceptor.pendingRetries, 0);

      // 若第二条也去排退避，pendingRetries 会变回 1。
      await expectLater(
        dio.get<dynamic>('/api'),
        throwsA(_isRateLimited()),
      );
      expect(interceptor.pendingRetries, 0);
      expect(adapter.calls, 1);
    });

    test('503 退避不开闸（只有 429 才做跨请求熔断）', () async {
      final adapter = ScriptedAdapter(
        (_, _) => jsonBody({'code': -1, 'message': 'busy'}, 503),
      );
      final gate = RateLimitGate(clock: () => _frozen);
      final dio = _dioWithGate(adapter, gate, retryCount: 1);

      await expectLater(
        dio.get<dynamic>('/api'),
        throwsA(
          isA<DioException>().having(
            (e) => e.response?.statusCode,
            'statusCode',
            503,
          ),
        ),
      );
      expect(adapter.calls, 2, reason: '503 仍按 retryCount 重试');
      expect(gate.isOpen, isFalse);
    });
  });
}
