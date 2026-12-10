import 'dart:async';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http2/http2.dart';

const _retryableMethods = {'GET', 'HEAD', 'OPTIONS'};
const _maxBackoffMs = 8000;

/// 默认只重试幂等方法；写操作需显式 `extra['retryable'] = true`。
bool isRetryableRequest(RequestOptions options) =>
    options.extra['retryable'] == true ||
    _retryableMethods.contains(options.method.toUpperCase());

/// 只重试「请求可能未到达服务器」的错误类型，4xx/5xx 走 [shouldRetryStatus]。
bool isRetryableError(DioExceptionType type) => switch (type) {
  DioExceptionType.connectionError ||
  DioExceptionType.connectionTimeout ||
  DioExceptionType.sendTimeout ||
  DioExceptionType.unknown => true,
  _ => false,
};

/// 本地客户端已关闭（`Dio.close(force: true)`）时适配器抛 `StateError`，
/// 被 dio 包成 `DioException.unknown`：重试只会在关闭的客户端上空转。
bool isClientClosedError(DioException err) => err.error is StateError;

/// 429/5xx 只在幂等方法上退避：写操作重发会重复弹幕/评论/投币。
bool shouldRetryStatus({required int? status, required String method}) =>
    status != null &&
    (status == 429 || (status >= 500 && status <= 599)) &&
    _retryableMethods.contains(method.toUpperCase());

/// 指数退避 `min(base * 2^attempt, 8000ms)`，再叠加 ±20% jitter。
Duration retryBackoff({
  required int attempt,
  required int baseDelayMs,
  Random? random,
}) {
  final exponential = attempt >= 16
      ? _maxBackoffMs
      : baseDelayMs * (1 << attempt);
  final cappedMs = exponential > _maxBackoffMs ? _maxBackoffMs : exponential;
  final jitter = 0.8 + (random ?? Random()).nextDouble() * 0.4;
  return Duration(milliseconds: (cappedMs * jitter).round());
}

/// 429 的最小退避：B 站风控下 500ms/1s 就重发属于「越退越紧」。
const rateLimitBackoff = Duration(seconds: 3);

/// 一次重试的实际等待时长：429 在 [retryBackoff] 之上给 [rateLimitBackoff] 地板。
Duration retryDelay({
  required int attempt,
  required int baseDelayMs,
  int? status,
  Random? random,
}) {
  final backoff = retryBackoff(
    attempt: attempt,
    baseDelayMs: baseDelayMs,
    random: random,
  );
  if (status == 429 && backoff < rateLimitBackoff) return rateLimitBackoff;
  return backoff;
}

class RetryInterceptor extends Interceptor {
  final Dio _client;
  final int _count;
  final int _delay;

  /// 已排定但未触发的重试 Timer：CancelToken 取消时必须停掉。
  final Set<Timer> _pendingTimers = {};

  RetryInterceptor(this._client, this._count, this._delay);

  /// 已排定但未触发的重试数：取消/完成后必须回落到 0。
  @visibleForTesting
  int get pendingRetries => _pendingTimers.length;

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    final options = err.requestOptions;
    if (options.responseType == ResponseType.stream) {
      return handler.next(err);
    }
    final response = err.response;
    final status = response?.statusCode;
    if (response != null) {
      if (options.followRedirects && options.maxRedirects > 0) {
        final redirectStatus = response.statusCode;
        if (redirectStatus != null &&
            300 <= redirectStatus &&
            redirectStatus < 400) {
          var redirectUrl = response.headers.value('location');
          if (redirectUrl != null) {
            var uri = Uri.parse(redirectUrl);
            if (!uri.hasScheme) {
              uri = options.uri.resolveUri(uri);
              redirectUrl = uri.toString();
            }
            (options..path = redirectUrl).maxRedirects--;
            if (redirectStatus == 303) {
              options
                ..data = null
                ..method = 'GET';
            }
            _client
                .fetch(options)
                .then(
                  (i) => handler.resolve(
                    i
                      ..redirects.add(
                        RedirectRecord(redirectStatus, options.method, uri),
                      )
                      ..isRedirect = true,
                  ),
                )
                .onError<DioException>((error, _) => handler.next(error));
            return;
          }
        }
      }
      if (!shouldRetryStatus(status: status, method: options.method)) {
        return handler.next(err);
      }
    } else {
      if (!isRetryableRequest(options) ||
          !isRetryableError(err.type) ||
          isClientClosedError(err)) {
        return handler.next(err);
      }
      if (err.error is TransportConnectionException) {
        // 网络中断, 此时请求可能已经被服务器所接收
        return handler.next(err);
      }
    }
    _scheduleRetry(err, handler, status: status);
  }

  void _scheduleRetry(
    DioException err,
    ErrorInterceptorHandler handler, {
    int? status,
  }) {
    final options = err.requestOptions;
    final retried = (options.extra['_rt'] as int?) ?? 0;
    if (retried >= _count) {
      return handler.next(err);
    }
    final cancelToken = options.cancelToken;
    options.extra['_rt'] = retried + 1;
    late final Timer timer;
    final delay = retryDelay(
      attempt: retried,
      baseDelayMs: _delay,
      status: status,
    );
    timer = Timer(delay, () async {
      _pendingTimers.remove(timer);
      try {
        handler.resolve(await _client.fetch(options));
      } on DioException catch (error) {
        handler.reject(error);
      }
    });
    _pendingTimers.add(timer);
    cancelToken?.whenCancel.then((cancelError) {
      if (!_pendingTimers.remove(timer)) return;
      timer.cancel();
      handler.reject(cancelError);
    });
  }

  RetryInterceptor copyWith({Dio? client, int? count, int? delay}) =>
      .new(client ?? _client, count ?? _count, delay ?? _delay);
}
