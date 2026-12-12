import 'package:piliplusplus/http/retry_interceptor.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'scripted_adapter.dart';

void main() {
  group('shouldRetryStatus', () {
    test('429 and 5xx retry on idempotent methods', () {
      for (final status in [429, 500, 502, 503, 599]) {
        for (final method in ['GET', 'HEAD', 'OPTIONS', 'get']) {
          expect(
            shouldRetryStatus(status: status, method: method),
            isTrue,
            reason: '$method $status',
          );
        }
      }
    });

    test('write methods never back off on 429/5xx', () {
      for (final status in [429, 500, 503]) {
        for (final method in ['POST', 'PUT', 'PATCH', 'DELETE']) {
          expect(
            shouldRetryStatus(status: status, method: method),
            isFalse,
            reason: '$method $status',
          );
        }
      }
    });

    test('other statuses do not retry', () {
      for (final status in [null, 200, 301, 304, 400, 403, 404, 412, 600]) {
        expect(
          shouldRetryStatus(status: status, method: 'GET'),
          isFalse,
          reason: '$status',
        );
      }
    });
  });

  group('RetryInterceptor on HTTP status', () {
    test('GET retries 503 and returns the later success', () async {
      final adapter = ScriptedAdapter(
        (_, call) => call == 1
            ? jsonBody({'code': -1, 'message': 'busy'}, 503)
            : jsonBody({'code': 0, 'data': 'ok'}, 200),
      );
      final dio = testDio(adapter, retryDelayMs: 20);
      final res = await dio.get<dynamic>('/api');
      expect(res.statusCode, 200);
      expect(adapter.calls, 2);
    });

    test('GET retries 429', () async {
      final adapter = ScriptedAdapter(
        (_, call) => call == 1
            ? jsonBody({'code': -509, 'message': 'too many'}, 429)
            : jsonBody({'code': 0}, 200),
      );
      final dio = testDio(adapter, retryDelayMs: 20);
      final res = await dio.get<dynamic>('/api');
      expect(res.statusCode, 200);
      expect(adapter.calls, 2);
    });

    test('POST is not retried on 503', () async {
      final adapter = ScriptedAdapter(
        (_, _) => jsonBody({'code': -1, 'message': 'busy'}, 503),
      );
      final dio = testDio(adapter, retryDelayMs: 20);
      await expectLater(
        dio.post<dynamic>('/api', data: {'a': 1}),
        throwsA(
          isA<DioException>().having(
            (e) => e.response?.statusCode,
            'statusCode',
            503,
          ),
        ),
      );
      expect(adapter.calls, 1);
    });

    test('POST is not retried on 429', () async {
      final adapter = ScriptedAdapter(
        (_, _) => jsonBody({'code': -429}, 429),
      );
      final dio = testDio(adapter, retryDelayMs: 20);
      await expectLater(
        dio.post<dynamic>('/api', data: {'a': 1}),
        throwsA(isA<DioException>()),
      );
      expect(adapter.calls, 1);
    });

    test('non-throttling 4xx is not retried', () async {
      for (final status in [400, 403, 404, 412]) {
        final adapter = ScriptedAdapter(
          (_, _) => jsonBody({'code': -412, 'message': 'blocked'}, status),
        );
        final dio = testDio(adapter, retryDelayMs: 20);
        await expectLater(
          dio.get<dynamic>('/api'),
          throwsA(isA<DioException>()),
          reason: '$status',
        );
        expect(adapter.calls, 1, reason: '$status');
      }
    });

    test('retry count is a hard cap', () async {
      final adapter = ScriptedAdapter(
        (_, _) => jsonBody({'code': -1}, 500),
      );
      final dio = testDio(adapter, retryCount: 1, retryDelayMs: 10);
      await expectLater(
        dio.get<dynamic>('/api'),
        throwsA(isA<DioException>()),
      );
      expect(adapter.calls, 2);
    });
  });
}
