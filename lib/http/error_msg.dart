import 'package:PiliPlus/http/error_msg.dart';
import 'package:PiliPlus/http/loading_state.dart';

/// 限流统一文案：429 熔断期间被立即失败的请求也用这一句，避免同一次风控
/// 出现两种说法。
const rateLimitMessage = '请求过于频繁，请稍后再试';

const errorMsg = {
  -352: '风控校验失败，请检查登录状态',
  -412: '请求被风控拦截，请稍后再试',
  -509: rateLimitMessage,
  -601: '账号异常，请重新登录后再试',
  -101: '账号未登录，请先登录',
  -429: rateLimitMessage,
  429: rateLimitMessage,
  -10403: '访问权限不足',
};

/// 业务码或 HTTP 状态码 → 可读文案；未知码返回 null，由调用方回退到默认文案。
///
/// B 站风控码在 body 里是负数（-412/-509/-429），HTTP 状态码是正数，
/// 二者共表查询。
String? errorMessage(int? code) {
  if (code == null) return null;
  final known = errorMsg[code] ?? errorMsg[-code];
  if (known != null) return known;
  if (code >= 500 && code <= 599) return '服务器异常（$code），请稍后重试';
  return null;
}

/// 业务失败（`code != 0`）的统一 [Error] 构造。
///
/// 调用点原先写 `apiError(res.data)`，把 `code` 直接丢掉：页面无法区分
/// `-352`（风控）/ `-101`（未登录）/ `-509`（限流），而风控类响应常常不回
/// message ⇒ 空 toast。这里让码表命中的码优先用码表文案（服务端那句
/// 「风控校验失败」不可读也不稳定），其余码用服务端 message，`code` 一律带到
/// [Error.code]，上层可 `switch (err.code)` 分支。
///
/// [data] 是 dio 的 `Response.data`：正常是 `Map`，异常形态（空 body / 非 Map）
/// 降级成「无 message、无 code」而不是抛 TypeError。
Error apiError(dynamic data) {
  final map = data is Map ? data : const <String, dynamic>{};
  final code = _errorCode(map['code']);
  return Error(
    errorMessage(code) ?? _nonEmptyString(map['message']),
    code: code,
  );
}

/// 业务码在 body 里偶尔是字符串（部分老 PHP 接口），两种都认。
int? _errorCode(dynamic value) => switch (value) {
  final int code => code,
  final num code => code.toInt(),
  final String code => int.tryParse(code),
  _ => null,
};

String? _nonEmptyString(dynamic value) =>
    value is String && value.isNotEmpty ? value : null;
