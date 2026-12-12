import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:piliplusplus/grpc/bilibili/rpc.pb.dart';
import 'package:piliplusplus/grpc/grpc_req.dart';
import 'package:piliplusplus/http/constants.dart';
import 'package:piliplusplus/http/loading_state.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:protobuf/well_known_types/google/protobuf/any.pb.dart' show Any;

import '../http/scripted_adapter.dart';

/// B1-08 / B1-09 / B1-13 的 gRPC 状态解析与传输选择。
///
/// 全部离线：用 [ScriptedAdapter] 顶替网络，断言的是 `GrpcReq.request` 的
/// **真实返回值**（不是关键字存在）；变红证据见 REPORT 的两条阴性对照。
void main() {
  final originalClient = GrpcReq.client;

  tearDown(() => GrpcReq.client = originalClient);

  /// 服务端「成功」的 gRPC 响应体（5 字节长度前缀 + protobuf）。
  Uint8List okFrame() =>
      GrpcReq.compressProtobuf(Status(code: 7).writeToBuffer());

  /// 服务端把错误信息编进 `grpc-status-details-bin` 的形态。
  String detailsBin({
    required int statusCode,
    required String statusMessage,
    required int detailCode,
    required String detailMessage,
  }) => base64.encode(
    Status(
      code: statusCode,
      message: statusMessage,
      details: [Any.pack(Status(code: detailCode, message: detailMessage))],
    ).writeToBuffer(),
  );

  group('B1-13 多值 grpc-status 头不再抛', () {
    test("grpc-status 多值（['0','0']）按第一个值走成功分支", () async {
      final harness = _Harness(
        okFrame(),
        headers: {
          'grpc-status': ['0', '0'],
        },
      );
      final state = await harness.request();

      expect(state, isA<Success<Status>>());
      expect((state as Success<Status>).response.code, 7);
      expect(harness.adapter.calls, 1);
    });

    test("grpc-status 多值且首个值非 0：返回 Error 而不是裸异常", () async {
      final harness = _Harness(
        Uint8List.fromList(utf8.encode('<html>portal</html>')),
        headers: {
          'grpc-status': ['13', '0'],
        },
      );

      // 旧写法在这里抛 `"grpc-status" header has more than one value`：Future 以
      // 异常结束，而调用方只 pattern-match Success ⇒ 页面停在 loading。
      final state = await harness.request();

      expect(state, isA<Error>());
      expect((state as Error).errMsg, isNotEmpty);
    });

    test('源码级：状态头判定整体在 try 内，且不再用 headers.value', () {
      final text = File('lib/grpc/grpc_req.dart').readAsStringSync();
      final start = text.indexOf('Future<LoadingState<T>> request<');
      expect(start, greaterThan(0), reason: 'request() 的锚点变了就要跟着改这条断言');
      final body = text.substring(start);

      final statusAt = body.indexOf("'Grpc-Status'");
      expect(statusAt, greaterThan(0));

      // 相对位置断言（不是关键字存在）：取地位于 statusAt 之前的**最后一个**
      // `try {`（request 里还有一处包 DioException 的 try），它的 `catch` 必须
      // 排在 statusAt 之后 —— 即判定真在这个 try 的花括号内。
      final tryAt = body.lastIndexOf('try {', statusAt);
      expect(tryAt, greaterThan(0), reason: 'B1-13：status 前面没有 try');
      final catchAt = body.indexOf('catch', tryAt);
      expect(
        catchAt,
        greaterThan(statusAt),
        reason: 'B1-13：Grpc-Status 的判定跑回 try 之外了',
      );

      expect(
        RegExp(r'headers\.value\(').hasMatch(body),
        isFalse,
        reason: 'Headers.value 在多值头时抛异常，应走 singleHeaderValue',
      );
      // 成功码与 details-bin 两处取值都必须是多值头安全的。
      expect('singleHeaderValue('.allMatches(body).length, 2);
    });
  });

  group('B1-08 服务端没给 message 时的兜底文案', () {
    test('纯函数：缺 details-bin 时文案非空、含 code 与 http 诊断', () {
      final parsed = GrpcReq.parseStatus(
        status: '13',
        httpStatus: 200,
        bodyLength: 42,
      );

      expect(parsed.fromServer, isFalse);
      expect(parsed.code, isNull);
      expect(parsed.msg, isNotEmpty);
      expect(parsed.msg, startsWith(GrpcReq.missingMsgPrefix));
      expect(parsed.msg, contains('code='));
      expect(parsed.msg, contains('http=200'));
      expect(parsed.msg, contains('len=42'));
      expect(parsed.msg, contains('grpc-status=13'));
    });

    test('端到端：门户页 HTML + 无状态头 ⇒ Error 文案带 http=200', () async {
      final harness = _Harness(
        Uint8List.fromList(utf8.encode('<html>login portal</html>')),
      );
      final state = await harness.request();

      expect(state, isA<Error>());
      final err = state as Error;
      expect(err.errMsg, isNotEmpty, reason: "旧实现在这里给 Error('') ⇒ 空 toast");
      expect(err.errMsg, startsWith(GrpcReq.missingMsgPrefix));
      expect(err.errMsg, contains('http=200'));
      expect(err.code, isNull);
    });

    test('服务端给了 message 的路径逐字不变（debug 形态 CODE/MSG）', () async {
      final bin = detailsBin(
        statusCode: 9,
        statusMessage: 'UNKNOWN',
        detailCode: -400,
        detailMessage: '风控校验失败',
      );

      final parsed = GrpcReq.parseStatus(
        status: '9',
        detailsBin: bin,
        httpStatus: 200,
      );
      expect(parsed.fromServer, isTrue);
      expect(parsed.code, -400);
      expect(parsed.msg, 'CODE: 9(UNKNOWN)\nMSG: 风控校验失败');
      expect(parsed.msg, isNot(startsWith(GrpcReq.missingMsgPrefix)));

      final harness = _Harness(
        Uint8List(0),
        headers: {
          'grpc-status': ['9'],
          'grpc-status-details-bin': [bin],
        },
      );
      final state = await harness.request();
      expect(state, isA<Error>());
      final err = state as Error;
      expect(err.errMsg, parsed.msg);
      expect(err.code, -400);
    });
  });

  group('B1-09 请求固定走注入的 HTTP/1.1 dio', () {
    test('POST 打到注入的 dio 实例，URL/请求体不变', () async {
      final payload = Status(code: 0);
      final harness = _Harness(okFrame(), payload: payload);
      await harness.request();

      expect(harness.adapter.calls, 1);
      final options = harness.requests.single;
      expect(options.method, 'POST');
      expect(
        options.uri.toString(),
        HttpString.appBaseUrl + _Harness.path,
        reason: 'URL 拼接方式不许变',
      );
      expect(options.data, GrpcReq.compressProtobuf(payload.writeToBuffer()));
      expect(
        options.headers[Headers.contentTypeHeader],
        'application/grpc',
        reason: 'gRPC 的 content-type 不许被 http11 路径改掉',
      );
    });

    test('默认实现指向 Request.http11Dio（HTTP/2 适配器读不到 trailers）', () {
      final text = File('lib/grpc/grpc_req.dart').readAsStringSync();
      expect(
        text,
        contains('static Dio Function() client = () => Request.http11Dio;'),
        reason: 'B1-09：gRPC 不许回到全局 Request()（开 h2 时是 Http2Adapter）',
      );
      expect(
        RegExp(r'await Request\(\)\.post').hasMatch(text),
        isFalse,
        reason: 'B1-09：仍有一处走全局 dio',
      );
    });
  });
}

/// 用 [ScriptedAdapter] 顶替网络的 `GrpcReq.request` 调用器。
class _Harness {
  _Harness(
    Uint8List body, {
    this.headers = const {},
    this.statusCode = 200,
    Status? payload,
  }) : _payload = payload ?? Status(code: 0) {
    adapter = ScriptedAdapter((options, call) {
      requests.add(options);
      return ResponseBody.fromBytes(body, statusCode, headers: headers);
    });
    dio = Dio(BaseOptions(baseUrl: HttpString.appBaseUrl))
      ..httpClientAdapter = adapter;
    GrpcReq.client = () => dio;
  }

  static const path = '/bilibili.test.v1.Test/Do';

  final Map<String, List<String>> headers;
  final int statusCode;
  final Status _payload;
  final requests = <RequestOptions>[];

  late final ScriptedAdapter adapter;
  late final Dio dio;

  Future<LoadingState<Status>> request() =>
      GrpcReq.request<Status>(path, _payload, Status.fromBuffer);
}
