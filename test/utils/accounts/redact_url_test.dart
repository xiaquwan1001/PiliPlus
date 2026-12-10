import 'package:PiliPlus/utils/accounts/redact_url.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('redactUrl 遮蔽 access_key 且保留其它参数', () {
    final redacted = redactUrl(
      'https://app.bilibili.com/x/v2/feed/index?build=2001100&access_key=SECRET_TOKEN&mobi_app=android',
    );

    expect(redacted.contains('SECRET_TOKEN'), isFalse);
    expect(redacted, contains('access_key=***'));
    expect(redacted, contains('build=2001100'));
    expect(redacted, contains('mobi_app=android'));
  });

  test('redactUrl 遮蔽 csrf/bili_jct/SESSDATA 且大小写不敏感', () {
    final redacted = redactUrl(
      'https://api.bilibili.com/x/a?csrf=CSRF_VALUE&bili_jct=JCT_VALUE&sessdata=SESS_VALUE#frag',
    );

    expect(redacted, isNot(contains('CSRF_VALUE')));
    expect(redacted, isNot(contains('JCT_VALUE')));
    expect(redacted, isNot(contains('SESS_VALUE')));
    expect(redacted, contains('csrf=***'));
    expect(redacted, contains('bili_jct=***'));
    expect(redacted, contains('sessdata=***'));
    // 片段标识不能吃掉
    expect(redacted, endsWith('#frag'));
  });

  test('redactUrl 处理 DioException 式的多行文本', () {
    final redacted = redactUrl(
      'DioException [badResponse]: uri: https://app.bilibili.com/x?a=1&access_key=TOKEN\n'
      'Response: 412',
    );

    expect(redacted, isNot(contains('TOKEN')));
    expect(redacted, contains('access_key=***'));
    expect(redacted, contains('Response: 412'));
  });

  test('redactUrl 不误伤普通参数与裸文本', () {
    expect(redactUrl('https://a.b.com/x?a=1&b=2'), 'https://a.b.com/x?a=1&b=2');
    expect(redactUrl('无参数'), '无参数');
    // 参数名只是前缀相似时不应被遮蔽
    expect(
      redactUrl('https://a.b.com/x?access_key_id=KEEP'),
      contains('KEEP'),
    );
  });
}
