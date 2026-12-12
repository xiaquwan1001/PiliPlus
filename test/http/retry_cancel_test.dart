import 'package:piliplusplus/http/retry_interceptor.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'scripted_adapter.dart';

void main() {
  group('isClientClosedError', () {
    test('adapter StateError is not a retryable network error', () {
      expect(
        isClientClosedError(
          DioException(
            requestOptions: RequestOptions(path: '/'),
            error: StateError('closed'),
          ),
        ),
        isTrue,
      );
      expect(
        isClientClosedError(
          DioException(
            requestOptions: RequestOptions(path: '/'),
            type: DioExceptionType.connectionError,
            error: 'SocketException: closed',
          ),
        ),
        isFalse,
      );
    });
  });

  group('RetryInterceptor cancellation', () {
    test('cancelling the token stops the pending retry timer', () async {
      final adapter = ScriptedAdapter(
        (_, call) => call == 1
            ? jsonBody({'code': -1}, 503)
            : jsonBody({'code': 0}, 200),
      );
      final dio = testDio(adapter, retryDelayMs: 300);
      final token = CancelToken();

      final future = dio.get<dynamic>('/api', cancelToken: token);
      final expectation = expectLater(
        future,
        throwsA(
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.cancel,
          ),
        ),
      );
      // 等重试真正排定（而不是让取消抢在首个错误之前）。
      final interceptor = retryInterceptorOf(dio);
      for (var waited = 0; interceptor.pendingRetries == 0; waited += 2) {
        expect(waited, lessThan(200), reason: '重试没有被排定');
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      expect(interceptor.pendingRetries, 1);
      token.cancel('page closed');
      await expectation;
      // 退避还没到点：挂起的 Timer 必须已经随 CancelToken 一起取消。
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(interceptor.pendingRetries, 0);
      // 远长于退避时间：也不能再产生新的请求。
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(adapter.calls, 1);
      expect(adapter.attempts, 1);
    });
  });

  group('RetryInterceptor after Dio.close(force: true)', () {
    test('retry after close fails fast without a new connection', () async {
      final adapter = ScriptedAdapter(
        (options, _) => throw DioException.connectionError(
          requestOptions: options,
          reason: 'connection aborted by close',
        ),
      );
      final dio = testDio(adapter, retryDelayMs: 50);

      final future = dio.get<dynamic>('/api');
      final expectation = expectLater(
        future,
        throwsA(isA<DioException>()),
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      // 关闭后适配器拒绝建连（StateError），不得产生新的网络请求。
      dio.close(force: true);
      await expectation;
      // 已排定的那一次重试撞上已关闭的适配器：建连前即被拒绝（无数据包），
      // 且随后不再排新的重试（不空转、不挂起）。
      expect(adapter.calls, 1);
      expect(adapter.attempts, 2);
      expect(retryInterceptorOf(dio).pendingRetries, 0);
    });

    test('a request issued after close never reaches the adapter', () async {
      final adapter = ScriptedAdapter((_, _) => jsonBody({'code': 0}, 200));
      final dio = testDio(adapter, retryDelayMs: 10);
      dio.close(force: true);
      await expectLater(
        dio.get<dynamic>('/api'),
        throwsA(isA<DioException>()),
      );
      expect(adapter.calls, 0);
    });
  });
}
