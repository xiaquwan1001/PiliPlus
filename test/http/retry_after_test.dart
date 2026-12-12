import 'package:piliplusplus/http/retry_interceptor.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'scripted_adapter.dart';

/// dio 把响应头键统一成小写；这里直接给已小写的键。
Headers _headers(Map<String, List<String>> raw) => Headers.fromMap(raw);

void main() {
  group('parseRetryAfter', () {
    test('delta-seconds 直接给出等待时长', () {
      expect(parseRetryAfter('5'), const Duration(seconds: 5));
      expect(parseRetryAfter(' 5 '), const Duration(seconds: 5));
    });

    test('HTTP-date 相对注入时钟换算', () {
      final clock = DateTime.utc(2015, 10, 21, 7, 28);
      expect(
        parseRetryAfter(
          'Wed, 21 Oct 2015 07:28:10 GMT',
          clock: () => clock,
        ),
        const Duration(seconds: 10),
      );
    });

    test('缺失/不可解析返回 null，交给指数退避', () {
      expect(parseRetryAfter(null), isNull);
      expect(parseRetryAfter(''), isNull);
      expect(parseRetryAfter('   '), isNull);
      expect(parseRetryAfter('soon'), isNull);
      expect(parseRetryAfter('Wed, 99 Xxx 2015 07:28:10 GMT'), isNull);
    });

    test('已过期/零/负值夹到 0（不制造负延时）', () {
      expect(parseRetryAfter('0'), Duration.zero);
      expect(parseRetryAfter('-5'), Duration.zero);
      expect(
        parseRetryAfter(
          'Wed, 21 Oct 2015 07:27:00 GMT',
          clock: () => DateTime.utc(2015, 10, 21, 7, 28),
        ),
        Duration.zero,
      );
    });

    test('荒谬的大值夹到 maxRetryAfter', () {
      expect(parseRetryAfter('3600'), maxRetryAfter);
      final clock = DateTime.utc(2015, 10, 21, 7, 28);
      expect(
        parseRetryAfter('Wed, 21 Oct 2015 08:28:00 GMT', clock: () => clock),
        maxRetryAfter,
      );
    });
  });

  group('resolveRetryDelay', () {
    test('服务端给了 Retry-After 就听它的（不被 429 的 3s 地板覆盖）', () {
      final headers = _headers({'retry-after': ['1']});
      expect(
        resolveRetryDelay(
          attempt: 0,
          baseDelayMs: 100,
          status: 429,
          headers: headers,
        ),
        const Duration(seconds: 1),
      );
    });

    test('没有可用 Retry-After 时回落到退避函数（429 仍有 3s 地板）', () {
      expect(
        resolveRetryDelay(
          attempt: 0,
          baseDelayMs: 100,
          status: 429,
          headers: _headers({'retry-after': ['0']}),
        ),
        rateLimitBackoff,
      );
      expect(
        resolveRetryDelay(
          attempt: 0,
          baseDelayMs: 100,
          status: 429,
          headers: _headers({'retry-after': ['bad']}),
        ),
        rateLimitBackoff,
      );
      expect(
        resolveRetryDelay(attempt: 0, baseDelayMs: 100, status: 429),
        rateLimitBackoff,
      );
    });

    test('多值 Retry-After 取第一个，不因 Headers.value 抛异常', () {
      expect(
        resolveRetryDelay(
          attempt: 0,
          baseDelayMs: 100,
          status: 429,
          headers: _headers({
            'retry-after': ['2', '9'],
          }),
        ),
        const Duration(seconds: 2),
      );
    });

    test('503 也认 Retry-After，且不受 429 地板影响', () {
      expect(
        resolveRetryDelay(
          attempt: 0,
          baseDelayMs: 100,
          status: 503,
          headers: _headers({'retry-after': ['2']}),
        ),
        const Duration(seconds: 2),
      );
    });
  });

  group('RetryInterceptor 使用 Retry-After', () {
    test('429 带 Retry-After: 1 时 1s 内重试（而不是等 3s 地板）', () async {
      final adapter = ScriptedAdapter(
        (_, call) => call == 1
            ? ResponseBody.fromString(
                '{"code":-429}',
                429,
                headers: {
                  Headers.contentTypeHeader: [Headers.jsonContentType],
                  'retry-after': ['1'],
                },
              )
            : ResponseBody.fromString(
                '{"code":0,"data":"ok"}',
                200,
                headers: {
                  Headers.contentTypeHeader: [Headers.jsonContentType],
                },
              ),
      );
      final dio = testDio(adapter);
      final watch = Stopwatch()..start();
      final res = await dio.get<dynamic>('/api');
      watch.stop();
      expect(res.statusCode, 200);
      expect(adapter.calls, 2);
      expect(
        watch.elapsed,
        lessThan(rateLimitBackoff),
        reason: '应服从 Retry-After，而不是 3s 地板',
      );
      expect(watch.elapsed, greaterThanOrEqualTo(const Duration(seconds: 1)));
    });
  });
}
