import 'package:piliplusplus/http/init.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Request.activateCookies（F3-11 setCookie 异步化）', () {
    test('顺序：refresh 完成后才 setWebCookie', () async {
      final log = <String>[];
      Future<void> refresh() async {
        log.add('refresh:start');
        await Future<void>.delayed(const Duration(milliseconds: 10));
        log.add('refresh:end');
      }

      Future<void> setWebCookie() => Future.sync(() => log.add('cookie'));

      await Request.activateCookies(
        refresh: refresh,
        setWebCookie: setWebCookie,
      );

      expect(log, ['refresh:start', 'refresh:end', 'cookie']);
    });

    test('refresh 抛异常：setWebCookie 仍执行且总体不抛', () async {
      var cookieRan = false;
      Future<void> refresh() async => throw StateError('refresh down');
      Future<void> setWebCookie() async => cookieRan = true;

      await expectLater(
        Request.activateCookies(refresh: refresh, setWebCookie: setWebCookie),
        completes,
      );
      expect(cookieRan, isTrue, reason: '单点失败必须降级继续');
    });

    test('setWebCookie 抛异常：不抛到调用方', () async {
      var refreshed = false;
      Future<void> refresh() async => refreshed = true;
      Future<void> setWebCookie() async => throw StateError('cookie down');

      await expectLater(
        Request.activateCookies(refresh: refresh, setWebCookie: setWebCookie),
        completes,
      );
      expect(refreshed, isTrue);
    });

    test('两个都抛：仍正常完成，不抛到启动链', () async {
      Future<void> refresh() async => throw StateError('a');
      Future<void> setWebCookie() async => throw StateError('b');

      await expectLater(
        Request.activateCookies(refresh: refresh, setWebCookie: setWebCookie),
        completes,
      );
    });
  });
}
