import 'package:PiliPlus/http/init.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Request.trustAnyCertificate', () {
    test('proxy mode does not trust certificates on its own', () {
      expect(
        Request.trustAnyCertificate(
          enableSystemProxy: true,
          debugMode: false,
          prefAllow: false,
        ),
        isFalse,
      );
    });

    test('Pref.badCertificateCallback governs proxy and direct mode alike', () {
      for (final proxy in [true, false]) {
        expect(
          Request.trustAnyCertificate(
            enableSystemProxy: proxy,
            debugMode: false,
            prefAllow: true,
          ),
          isTrue,
          reason: 'proxy=$proxy',
        );
        expect(
          Request.trustAnyCertificate(
            enableSystemProxy: proxy,
            debugMode: false,
            prefAllow: false,
          ),
          isFalse,
          reason: 'proxy=$proxy',
        );
      }
    });

    test('debug mode keeps main.dart semantics', () {
      expect(
        Request.trustAnyCertificate(
          enableSystemProxy: false,
          debugMode: true,
          prefAllow: false,
        ),
        isTrue,
      );
    });
  });

  group('Request.buildBaseOptions', () {
    test('send timeout is set alongside connect/receive', () {
      final options = Request.buildBaseOptions(enableHttp2: false);
      expect(options.sendTimeout, Request.requestTimeout);
      expect(options.connectTimeout, Request.requestTimeout);
      expect(options.receiveTimeout, Request.requestTimeout);
      expect(options.sendTimeout, isNotNull);
    });

    test('http2 keeps its header set without keep-alive', () {
      final options = Request.buildBaseOptions(enableHttp2: true);
      expect(options.headers?.containsKey('connection'), isFalse);
      expect(options.headers?['user-agent'], isNotNull);
    });
  });
}
