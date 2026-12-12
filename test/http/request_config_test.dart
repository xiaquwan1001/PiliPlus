import 'package:piliplusplus/http/init.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Request.trustAnyCertificate', () {
    // 旧签名有个 `enableSystemProxy` 死参（函数体从不读它），测试传什么都过，
    // 守的是签名而不是接线。现在参数已删除：开关只剩这两个真实输入。
    test('Pref.badCertificateCallback decides for direct connections', () {
      expect(
        Request.trustAnyCertificate(debugMode: false, prefAllow: false),
        isFalse,
      );
      expect(
        Request.trustAnyCertificate(debugMode: false, prefAllow: true),
        isTrue,
      );
    });

    test('debug mode keeps main.dart semantics', () {
      expect(
        Request.trustAnyCertificate(debugMode: true, prefAllow: false),
        isTrue,
      );
    });

    test('a pref flip alone flips the answer (not a constant)', () {
      // 阴性对照：如果实现被改成常量/只读 debugMode，这里必红。
      expect(
        Request.trustAnyCertificate(debugMode: false, prefAllow: true),
        isNot(Request.trustAnyCertificate(debugMode: false, prefAllow: false)),
      );
    });
  });

  group('Request.buildBaseOptions', () {
    test('send timeout is a separate 60s upper bound for request bodies', () {
      final options = Request.buildBaseOptions(enableHttp2: false);
      expect(options.sendTimeout, Request.requestSendTimeout);
      expect(Request.requestSendTimeout, const Duration(seconds: 60));
      // dio 的 sendTimeout 是整个 body 的墙钟上限：不能与 receive 的 10s 共用，
      // 否则弱网下 2MB 上传必然失败（AUDIT P2-3 / REVIEW-PN P1-2）。
      expect(options.sendTimeout, isNot(Request.requestTimeout));
    });

    test('connect and receive timeouts stay at 10s', () {
      final options = Request.buildBaseOptions(enableHttp2: false);
      expect(options.connectTimeout, Request.requestTimeout);
      expect(options.receiveTimeout, Request.requestTimeout);
      expect(options.connectTimeout, const Duration(milliseconds: 10000));
    });

    test('http2 keeps its header set without keep-alive', () {
      final options = Request.buildBaseOptions(enableHttp2: true);
      expect(options.headers.containsKey('connection'), isFalse);
      expect(options.headers['user-agent'], isNotNull);
    });
  });
}
