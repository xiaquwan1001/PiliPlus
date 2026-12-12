import 'dart:async';
import 'dart:io' show HttpDate;
import 'dart:math';

import 'package:piliplusplus/http/error_msg.dart';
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

/// `Retry-After` 的等待上限：服务端给一个荒谬值（如 3600s）时不能把请求挂死。
@visibleForTesting
const maxRetryAfter = Duration(seconds: 30);

/// 解析 `Retry-After`（RFC 9110 §10.2.3）：既允许 delta-seconds（`120`），
/// 也允许 HTTP-date（`Wed, 21 Oct 2015 07:28:00 GMT`）。
///
/// 返回 null 表示缺失/不可解析（调用方回退到指数退避）；负值夹到 0，超过
/// [maxRetryAfter] 夹到上限。
Duration? parseRetryAfter(
  String? value, {
  DateTime Function() clock = DateTime.now,
}) {
  final raw = value?.trim();
  if (raw == null || raw.isEmpty) return null;
  Duration? parsed;
  final seconds = int.tryParse(raw);
  if (seconds != null) {
    parsed = Duration(seconds: seconds);
  } else {
    try {
      parsed = HttpDate.parse(raw).difference(clock());
    } on Exception {
      return null;
    }
  }
  if (parsed.isNegative) return Duration.zero;
  return parsed > maxRetryAfter ? maxRetryAfter : parsed;
}

/// 取单值响应头：`Headers.value` 在多值头时会抛异常，而拦截器里抛异常会把
/// 错误路径搅乱，这里只取第一个值。
String? singleHeaderValue(Headers? headers, String name) {
  final values = headers?[name];
  return values == null || values.isEmpty ? null : values.first;
}

/// 服务端显式给了 `Retry-After` 就听它的，否则回退到 [retryDelay]。
///
/// 只接受正数：`Retry-After: 0` 与「已过期的 date」等于没有退避要求，
/// 仍应保留 [rateLimitBackoff] 的 429 地板。
Duration resolveRetryDelay({
  required int attempt,
  required int baseDelayMs,
  int? status,
  Headers? headers,
  DateTime Function() clock = DateTime.now,
  Random? random,
}) {
  final retryAfter = parseRetryAfter(
    singleHeaderValue(headers, 'retry-after'),
    clock: clock,
  );
  if (retryAfter != null && retryAfter > Duration.zero) return retryAfter;
  return retryDelay(
    attempt: attempt,
    baseDelayMs: baseDelayMs,
    status: status,
    random: random,
  );
}

const _redirectStatuses = {301, 302, 303, 307, 308};

/// 需要手动跟随的 3xx：304/305/306 不是重定向，旧实现把它们也当重定向处理。
bool isRedirectStatus(int? status) =>
    status != null && _redirectStatuses.contains(status);

/// 重定向后的请求形态（RFC 9110 §15.4 + 浏览器惯例）：
///
/// - 301/302：非 GET/HEAD 降级为 GET 并丢弃 body。历史上把 POST 原样重放到
///   新地址（含 body）会改变语义，两端实现（浏览器/dio/okhttp）都按 GET 处理。
/// - 303：一律 GET（HEAD 仍 HEAD），丢弃 body。
/// - 307/308：必须保 method 与 body，308 还是永久重定向。改 method 即语义错误。
@visibleForTesting
({String method, bool dropBody}) redirectRequestShape({
  required int status,
  required String method,
}) {
  final upper = method.toUpperCase();
  switch (status) {
    case 303:
      return (method: upper == 'HEAD' ? 'HEAD' : 'GET', dropBody: true);
    case 301:
    case 302:
      if (upper == 'GET' || upper == 'HEAD') {
        return (method: upper, dropBody: false);
      }
      return (method: 'GET', dropBody: true);
    default:
      // 307/308（以及未知状态）保持原样。
      return (method: upper, dropBody: false);
  }
}

/// 307/308 必须原样重发 body，但 `FormData`/`Stream` 这类 body 是一次性/不可
/// 重放的：重发会发出空实体或直接抛错。只有这几个简单类型可以按原样重发。
bool isReplayableBody(Object? data) =>
    data == null || data is String || data is List<int> || data is Map;

/// 把 [redirectRequestShape] 落到请求上：丢 body 时同时剥掉 content-type/
/// content-length，否则重定向后的 GET 会带一个空 body 的实体头。
void applyRedirectShape(RequestOptions options, int status) {
  final shape = redirectRequestShape(status: status, method: options.method);
  if (shape.dropBody) {
    options
      ..data = null
      ..headers.remove(Headers.contentTypeHeader)
      ..headers.remove(Headers.contentLengthHeader);
  }
  options.method = shape.method;
}

/// 跨请求 429 熔断：任一时刻只允许一条请求在退避，其余请求立即失败。
///
/// 否则并发的每条请求都会各自撞 429、各自重试，退避窗口重叠，对风控接口
/// 只会「越退越紧」。时钟可注入，便于测试不依赖真实时间。
@visibleForTesting
class RateLimitGate {
  RateLimitGate({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  DateTime? _openUntil;

  /// 剩余退避时长；未熔断时为 [Duration.zero]。
  Duration get remaining {
    final until = _openUntil;
    if (until == null) return Duration.zero;
    final left = until.difference(_clock());
    return left.isNegative ? Duration.zero : left;
  }

  bool get isOpen => remaining > Duration.zero;

  /// 尝试占用唯一的退避名额；已在退避中返回 false（调用方应立即失败）。
  bool tryEnter(Duration backoff) {
    if (isOpen) return false;
    _openUntil = _clock().add(backoff);
    return true;
  }

  void reset() => _openUntil = null;
}

class RetryInterceptor extends Interceptor {
  final Dio _client;
  final int _count;
  final int _delay;

  /// 429 熔断闸门：http2 客户端与 http11 克隆共享同一个（见 [copyWith]）。
  final RateLimitGate rateLimitGate;

  /// 已排定但未触发的重试 Timer：CancelToken 取消时必须停掉。
  final Set<Timer> _pendingTimers = {};

  RetryInterceptor(
    this._client,
    this._count,
    this._delay, {
    RateLimitGate? rateLimitGate,
  }) : rateLimitGate = rateLimitGate ?? RateLimitGate();

  /// 已排定但未触发的重试数：取消/完成后必须回落到 0。
  @visibleForTesting
  int get pendingRetries => _pendingTimers.length;

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final remaining = rateLimitGate.remaining;
    if (remaining > Duration.zero) {
      // 熔断期内的新请求不再发出：立刻失败，文案与其他 429 一致。
      return handler.reject(rateLimitedError(options));
    }
    handler.next(options);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    final options = err.requestOptions;
    if (options.responseType == ResponseType.stream) {
      return handler.next(err);
    }
    final response = err.response;
    final status = response?.statusCode;
    if (response != null) {
      if (options.followRedirects &&
          options.maxRedirects > 0 &&
          isRedirectStatus(status)) {
        final location = response.headers.value('location');
        if (location != null) {
          final redirectStatus = status!;
          final shape = redirectRequestShape(
            status: redirectStatus,
            method: options.method,
          );
          // 307/308 保留 body：不可重放的 body 重发会发空实体或抛错，如实上抛。
          if (!shape.dropBody && !isReplayableBody(options.data)) {
            return handler.next(err);
          }
          var uri = Uri.parse(location);
          if (!uri.hasScheme) {
            uri = options.uri.resolveUri(uri);
          }
          final method = options.method;
          applyRedirectShape(options, redirectStatus);
          options
            ..path = uri.toString()
            ..maxRedirects = options.maxRedirects - 1;
          _client
              .fetch(options)
              .then(
                (i) => handler.resolve(
                  i
                    ..redirects.add(RedirectRecord(status, method, uri))
                    ..isRedirect = true,
                ),
              )
              .onError<DioException>((error, _) => handler.next(error));
          return;
        }
      }
      if (status == 429) {
        final attempt = (options.extra['_rt'] as int?) ?? 0;
        // 只有真会安排重试的请求才允许占用退避窗口：写操作（弹幕/评论/投币）
        // 与已用尽重试的请求不重试，若开闸就会把全 App 的请求一起拒掉。
        if (!shouldRetryStatus(status: status, method: options.method) ||
            attempt >= _count) {
          return handler.next(err);
        }
        final delay = resolveRetryDelay(
          attempt: attempt,
          baseDelayMs: _delay,
          status: status,
          headers: response.headers,
        );
        if (!rateLimitGate.tryEnter(delay)) {
          // 已有一条在退避：其余请求立即失败，不再排新的退避窗口。
          return handler.reject(rateLimitedError(options));
        }
        return _scheduleRetry(err, handler, delay: delay);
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
    Duration? delay,
  }) {
    final options = err.requestOptions;
    final retried = (options.extra['_rt'] as int?) ?? 0;
    if (retried >= _count) {
      return handler.next(err);
    }
    final cancelToken = options.cancelToken;
    options.extra['_rt'] = retried + 1;
    late final Timer timer;
    final wait =
        delay ??
        retryDelay(attempt: retried, baseDelayMs: _delay, status: status);
    timer = Timer(wait, () async {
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
      RetryInterceptor(
        client ?? _client,
        count ?? _count,
        delay ?? _delay,
        rateLimitGate: rateLimitGate,
      );
}

/// 熔断/被挤掉的 429 用的统一失败：合成一个 429 响应，让上层
/// `Request.dioErrorResponse` 走 [errorMessage] 拿到同一句文案。
@visibleForTesting
DioException rateLimitedError(RequestOptions options) => DioException(
  requestOptions: options,
  response: Response(
    requestOptions: options,
    statusCode: 429,
    data: {'code': -429, 'message': rateLimitMessage},
  ),
  type: DioExceptionType.badResponse,
  error: rateLimitMessage,
);
