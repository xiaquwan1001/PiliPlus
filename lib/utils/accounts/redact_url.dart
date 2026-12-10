/// 会把凭据塞进 query/form 的参数名（匹配时大小写不敏感）
const _credentialParams = [
  'access_key',
  'access_token',
  'refresh_token',
  'csrf',
  'bili_jct',
  'sessdata',
];

final _credentialReg = RegExp(
  '((?:${_credentialParams.join('|')})=)[^&#\\s]*',
  caseSensitive: false,
);

/// 脱敏文本里的凭据参数值（用于日志与 toast）。
///
/// 保留参数名，只把值替换成 `***`，方便排查是哪个参数；未命中的内容原样返回。
/// [text] 可以是 URL，也可以是包含 URL 的多行错误信息（如 `DioException.toString()`）。
String redactUrl(String text) =>
    text.replaceAllMapped(_credentialReg, (match) => '${match[1]}***');
