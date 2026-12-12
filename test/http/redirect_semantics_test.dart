import 'dart:async';

import 'package:piliplusplus/http/retry_interceptor.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'scripted_adapter.dart';

ResponseBody _redirect(int status, String location) =>
    ResponseBody.fromString(
      '{"code":-1,"message":"moved"}',
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
        'location': [location],
      },
    );

ResponseBody _ok() => ResponseBody.fromString(
  '{"code":0,"data":"ok"}',
  200,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

void main() {
  group('isRedirectStatus', () {
    test('只有 301/302/303/307/308 是重定向', () {
      for (final status in [301, 302, 303, 307, 308]) {
        expect(isRedirectStatus(status), isTrue, reason: '$status');
      }
      for (final status in [null, 200, 300, 304, 305, 306, 400]) {
        expect(isRedirectStatus(status), isFalse, reason: '$status');
      }
    });
  });

  group('redirectRequestShape', () {
    test('301/302 把非 GET/HEAD 降级为 GET 并丢 body', () {
      for (final status in [301, 302]) {
        for (final method in ['POST', 'PUT', 'PATCH', 'DELETE', 'post']) {
          final shape = redirectRequestShape(
            status: status,
            method: method,
          );
          expect(shape.method, 'GET', reason: '$method $status');
          expect(shape.dropBody, isTrue, reason: '$method $status');
        }
      }
    });

    test('301/302 对 GET/HEAD 保持 method 与 body 状态', () {
      for (final status in [301, 302]) {
        for (final method in ['GET', 'HEAD', 'get']) {
          final shape = redirectRequestShape(
            status: status,
            method: method,
          );
          expect(shape.method, method.toUpperCase(), reason: '$method $status');
          expect(shape.dropBody, isFalse, reason: '$method $status');
        }
      }
    });

    test('303 一律 GET，HEAD 保持 HEAD', () {
      for (final method in ['POST', 'PUT', 'GET', 'post']) {
        final shape = redirectRequestShape(status: 303, method: method);
        expect(shape.method, 'GET', reason: method);
        expect(shape.dropBody, isTrue, reason: method);
      }
      final head = redirectRequestShape(status: 303, method: 'HEAD');
      expect(head.method, 'HEAD');
      expect(head.dropBody, isTrue);
    });

    test('307/308 必须保 method 与 body', () {
      for (final status in [307, 308]) {
        for (final method in ['POST', 'PUT', 'PATCH', 'GET', 'post']) {
          final shape = redirectRequestShape(
            status: status,
            method: method,
          );
          expect(shape.method, method.toUpperCase(), reason: '$method $status');
          expect(shape.dropBody, isFalse, reason: '$method $status');
        }
      }
    });
  });

  group('isReplayableBody', () {
    test('只有 null/String/List<int>/Map 可重放', () {
      expect(isReplayableBody(null), isTrue);
      expect(isReplayableBody('payload'), isTrue);
      expect(isReplayableBody(<int>[1, 2]), isTrue);
      expect(isReplayableBody({'a': 1}), isTrue);
      expect(isReplayableBody(FormData.fromMap({'a': 'b'})), isFalse);
      expect(isReplayableBody(Stream<int>.fromIterable([1])), isFalse);
    });
  });

  group('RetryInterceptor 跟随重定向', () {
    test('POST + 302 → 第二跳是 GET 且不带 body', () async {
      late RequestOptions second;
      final adapter = ScriptedAdapter((options, call) {
        if (call == 1) return _redirect(302, '/moved');
        second = options;
        return _ok();
      });
      final dio = testDio(adapter);
      final res = await dio.post<dynamic>(
        '/api',
        data: {'a': 1},
        options: Options(contentType: Headers.jsonContentType),
      );

      expect(res.statusCode, 200);
      expect(res.isRedirect, isTrue);
      expect(res.redirects.single.statusCode, 302);
      expect(res.redirects.single.method, 'POST');
      expect(adapter.calls, 2);
      expect(second.method, 'GET');
      expect(second.data, isNull);
      expect(second.headers.containsKey(Headers.contentTypeHeader), isFalse);
      expect(second.uri.toString(), 'https://example.invalid/moved');
    });

    test('POST + 308 → 第二跳仍是 POST 且 body 不变', () async {
      late RequestOptions second;
      final adapter = ScriptedAdapter((options, call) {
        if (call == 1) return _redirect(308, 'https://example.invalid/v2/api');
        second = options;
        return _ok();
      });
      final dio = testDio(adapter);
      final res = await dio.post<dynamic>('/api', data: {'a': 1});

      expect(res.statusCode, 200);
      expect(adapter.calls, 2);
      expect(second.method, 'POST');
      expect(second.data, {'a': 1});
      expect(second.uri.toString(), 'https://example.invalid/v2/api');
    });

    test('307 对 GET 也保持 method', () async {
      late RequestOptions second;
      final adapter = ScriptedAdapter((options, call) {
        if (call == 1) return _redirect(307, '/moved');
        second = options;
        return _ok();
      });
      final dio = testDio(adapter);
      final res = await dio.get<dynamic>('/api');
      expect(res.statusCode, 200);
      expect(second.method, 'GET');
    });

    test('POST + 307（String body）原样重发且 method 不变', () async {
      late RequestOptions second;
      final adapter = ScriptedAdapter((options, call) {
        if (call == 1) return _redirect(307, '/moved');
        second = options;
        return _ok();
      });
      final dio = testDio(adapter);
      final res = await dio.post<dynamic>('/api', data: 'payload');

      expect(res.statusCode, 200);
      expect(adapter.calls, 2);
      expect(second.method, 'POST');
      expect(second.data, 'payload');
    });

    test('POST + 307（FormData body）不重发，错误如实上抛', () async {
      final adapter = ScriptedAdapter(
        (_, _) => _redirect(307, '/moved'),
      );
      final dio = testDio(adapter);
      final form = FormData.fromMap({'a': 'b'});

      await expectLater(
        dio.post<dynamic>('/api', data: form),
        throwsA(
          isA<DioException>().having(
            (e) => e.response?.statusCode,
            'statusCode',
            307,
          ),
        ),
      );
      expect(adapter.calls, 1, reason: '不可重放的 body 不得按 307 重发');
    });

    test('304 带 location 不是重定向，不跟第二跳', () async {
      final adapter = ScriptedAdapter(
        (_, _) => _redirect(304, '/moved'),
      );
      final dio = testDio(adapter);
      await expectLater(
        dio.get<dynamic>('/api'),
        throwsA(
          isA<DioException>().having(
            (e) => e.response?.statusCode,
            'statusCode',
            304,
          ),
        ),
      );
      expect(adapter.calls, 1);
    });

    test('重定向次数用尽后不再跟随（硬上限）', () async {
      final adapter = ScriptedAdapter(
        (_, _) => _redirect(302, '/loop'),
      );
      final dio = testDio(adapter);
      await expectLater(
        dio.get<dynamic>('/api'),
        throwsA(
          isA<DioException>().having(
            (e) => e.response?.statusCode,
            'statusCode',
            302,
          ),
        ),
      );
      // maxRedirects 默认 5：首跳 + 5 次跟随后放弃。
      expect(adapter.calls, 6);
    });
  });
}
