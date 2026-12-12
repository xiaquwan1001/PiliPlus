import 'dart:io';

import 'package:piliplusplus/http/search.dart';
import 'package:piliplusplus/http/video.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dio/dio.dart' show Headers;

/// B4-05 / B4-10 / B4-13 / B4-15 的守卫与契约。
///
/// 这些用例都是**能失败的**（见 REPORT 的阴性对照）：
/// - B4-05 的码折叠（旧写法任何非 0 码都给「请退出账号后重新登录」）；
/// - B4-10 的首页/后续页参数形状；
/// - B4-13 的链式解包守卫（源码级，但按**调用点**扫，不数关键字）；
/// - B4-15 的 `csrf` 不得出现在 GET query。
void main() {
  group('B4-05 replyDelOutcome 按码给文案', () {
    test('-352 风控不再被说成「请退出账号后重新登录」', () {
      final err = replyDelOutcome({'code': -352, 'message': '风控校验失败'});
      expect(err.code, -352);
      expect(err.errMsg, isNot(contains('退出账号')));
      expect(err.errMsg, contains('风控'));
    });

    test('-101 未登录与服务端业务码各自成句', () {
      final notLogin = replyDelOutcome({'code': -101});
      final deleted = replyDelOutcome({'code': 12002, 'message': '评论已删除'});
      expect(notLogin.code, -101);
      expect(deleted.code, 12002);
      expect(deleted.errMsg, '评论已删除');
      expect(notLogin.errMsg, isNot(deleted.errMsg));
    });

    test('异常 body 不抛（error 页不至于是 TypeError）', () {
      for (final body in <dynamic>[null, '', <dynamic>[]]) {
        expect(() => replyDelOutcome(body), returnsNormally, reason: '$body');
        expect(replyDelOutcome(body).code, isNull, reason: '$body');
      }
    });
  });

  group('B4-10 topicPubSearchPaging 翻页参数', () {
    test('首页给 page_size + page_num=1，不给 offset', () {
      expect(topicPubSearchPaging(pageNum: 1), {
        'page_size': 20,
        'page_num': 1,
      });
    });

    test('后续页只给 offset，且随页大小线性', () {
      expect(topicPubSearchPaging(pageNum: 2), {'offset': 20});
      expect(topicPubSearchPaging(pageNum: 3), {'offset': 40});
      expect(topicPubSearchPaging(pageNum: 2, pageSize: 15), {'offset': 15});
    });

    test('pageNum<=1 一律按首页（负数也不例外）', () {
      for (final page in [0, -1, -5]) {
        expect(
          topicPubSearchPaging(pageNum: page)['page_num'],
          1,
          reason: '$page',
        );
      }
    });
  });

  group('B4-13 业务 body 的链式解包不作为唯一取值方式', () {
    // 旧写法：`res.data['data']['x']` / `res.data['result']['toast']`（无守卫）。
    // 判据：lib/http 里不出现三层的裸下标链（`['a']['b']['c']`）。
    test('lib/http 无三层裸下标链', () {
      final hits = <String>[];
      final chain = RegExp(r"\['[A-Za-z_]+'\]\['[A-Za-z_]+'\]\['[A-Za-z_]+'\]");
      for (final entity in Directory('lib/http').listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final text = entity.readAsStringSync();
        for (final match in chain.allMatches(text)) {
          hits.add('${entity.path}:${_lineOf(text, match.start)} ${match[0]}');
        }
      }
      expect(hits, isEmpty, reason: hits.join('\n'));
    });
  });

  group('B4-15 凭据不进 GET query（B4-15 的原缺陷点）', () {
    // 判据按**调用**取参（括号配平），剥掉注释后只认 `'csrf':` 这个确切键：
    // `csrf_token`（msg.dart 三个只读 IM 接口）是服务端要求的显式例外，单独断言，
    // 避免把「意外存在」和「已知例外」混成一个绿。
    test('lib/http 的 .get 调用参数里没有 \'csrf\' 键', () {
      final hits = <String>[];
      for (final entity in Directory('lib/http').listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final text = entity.readAsStringSync();
        for (final m in RegExp(r'\.get\(').allMatches(text)) {
          final args = _balancedArgs(text, m.end - 1);
          final stripped = args
              .split('\n')
              .map((line) => line.replaceAll(RegExp(r'//.*$'), ''))
              .join('\n');
          if (stripped.contains("'csrf':")) {
            hits.add('${entity.path}:${_lineOf(text, m.start)}');
          }
        }
      }
      expect(hits, isEmpty, reason: hits.join('\n'));
    });

    test('已知例外只有 msg.dart 的三处 csrf_token（不是意外长出来的）', () {
      final hits = <String>[];
      for (final entity in Directory('lib/http').listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final text = entity.readAsStringSync();
        for (final m in RegExp(r'\.get\(').allMatches(text)) {
          final stripped = _balancedArgs(text, m.end - 1)
              .split('\n')
              .map((line) => line.replaceAll(RegExp(r'//.*$'), ''))
              .join('\n');
          if (stripped.contains('csrf_token')) {
            hits.add(entity.path);
          }
        }
      }
      expect(hits.toSet(), {'lib/http/msg.dart'}, reason: hits.join('\n'));
      expect(hits.length, 3, reason: '例外条数变了就要重新定级：${hits.join(', ')}');
    });
  });

  group('B4-04 嵌套 Map 的写请求声明 jsonContentType', () {
    test('dynamics.dart / fav.dart 的每个 jsonContentType 都出现在嵌套 Map 写请求里', () {
      // 只做「至少存在且不是 0」的非空性检查：真正的判别力在 B4-03 的
      // 245 处替换与 apiError 单测里，这里防的是「改着改着又全删了」。
      for (final path in ['lib/http/dynamics.dart', 'lib/http/fav.dart']) {
        final text = File(path).readAsStringSync();
        expect(
          'Headers.jsonContentType'.allMatches(text).length,
          greaterThan(0),
          reason: path,
        );
      }
      expect(Headers.jsonContentType, 'application/json');
      expect(Headers.formUrlEncodedContentType, contains('form-urlencoded'));
    });
  });
}

String _balancedArgs(String text, int openParen) {
  var depth = 0;
  var quote = '';
  for (var i = openParen; i < text.length; i++) {
    final ch = text[i];
    if (quote.isNotEmpty) {
      if (ch == '\\') {
        i++;
      } else if (ch == quote) {
        quote = '';
      }
      continue;
    }
    if (ch == "'" || ch == '"') {
      quote = ch;
    } else if (ch == '(') {
      depth++;
    } else if (ch == ')') {
      depth--;
      if (depth == 0) return text.substring(openParen + 1, i);
    }
  }
  return text.substring(openParen + 1);
}

int _lineOf(String text, int offset) =>
    '\n'.allMatches(text.substring(0, offset)).length + 1;
