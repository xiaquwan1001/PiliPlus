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
