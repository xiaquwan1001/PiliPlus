import 'dart:convert';
import 'dart:typed_data';

import 'package:piliplusplus/grpc/bilibili/rpc.pb.dart';
import 'package:piliplusplus/http/constants.dart';
import 'package:piliplusplus/http/error_msg.dart' show errorMessage;
import 'package:piliplusplus/http/init.dart';
import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/http/retry_interceptor.dart' show singleHeaderValue;
import 'package:piliplusplus/models/common/account_type.dart';
import 'package:piliplusplus/utils/accounts.dart';
import 'package:piliplusplus/utils/accounts/account.dart';
import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart'
    show kDebugMode, compute, visibleForTesting;
import 'package:protobuf/protobuf.dart' show GeneratedMessage;

abstract final class GrpcReq {
  static const _isolateSize = 256 * 1024;
  static const _gzipMinLength = 64;

  /// 服务端没给 message（缺 `grpc-status-details-bin` / details 为空 / 门户页
  /// 顶掉响应）时，兜底文案的固定前缀。
  ///
  /// [Error] 只有 `errMsg`/`code` 两个字段，调用方据此区分「服务端给了 message」
  /// 与「我们自己兜的」：命中前缀即后者（见 [parseStatus]）。
  static const missingMsgPrefix = 'grpc: 状态未知';

  /// gRPC 请求所用的 dio：**固定** HTTP/1.1 适配器，不跟 `Pref.enableHttp2` 走。
  ///
  /// `grpc-status` / `grpc-status-details-bin` 按 gRPC 规范放在 **trailers** 里，
  /// 而仓内 `dio_http2_adapter` 全程不读 trailers（包内 `trailer` 零命中）⇒ 开
  /// 「启用HTTP/2」后状态头整批丢失，只能落到本文件的「无状态」分支。B 站网关在
  /// HTTP/1.1 下把同样的头放在响应 headers 里，故 gRPC 一律走 [Request.http11Dio]
  /// （`Pref.enableHttp2` 为 false 时它就是全局 `dio`，默认配置行为不变）。
  /// 提成可替换的函数只为让单测能断言「请求确实走这个实例」。
  @visibleForTesting
  static Dio Function() client = () => Request.http11Dio;

  /// 把「成功码判定 + details-bin 解析 + 兜底文案」抽成纯函数，便于离线单测。
  ///
  /// [detailsBin] 非空时与旧实现**逐字一致**（debug 分支带 `CODE:`/`MSG:` 前缀）；
  /// 解析不出任何 message 时回填 [missingMsgPrefix] 开头的可诊断文案。
  /// `base64Decode` 的 `FormatException` 仍向上抛，由 [request] 的 try 折成 [Error]。
  ///
  /// 返回 `fromServer` 标记 message 是否来自服务端（`false` 即兜底文案）。
  @visibleForTesting
  static ({int? code, String msg, bool fromServer}) parseStatus({
    String? status,
    String? detailsBin,
    int? httpStatus,
    int? bodyLength,
  }) {
    int? code;
    var msg = detailsBin ?? '';
    if (msg.isNotEmpty) {
      final padding = -msg.length & 3;
      if (padding != 0) {
        msg += '=' * padding;
      }
      final msgBytes = base64Decode(msg);
      try {
        final grpcMsg = Status.fromBuffer(msgBytes);
        final details = grpcMsg.details
            .map((e) => Status.fromBuffer(e.value))
            .toList();
        code = details.firstOrNull?.code;
        // UNKNOWN : -400 : msg
        final errMsg = details.map((e) => e.message).join('\n');
        msg = kDebugMode
            ? 'CODE: ${grpcMsg.code}(${grpcMsg.message})\n'
                  'MSG: $errMsg'
            : errMsg;
      } catch (e) {
        msg = utf8.decode(msgBytes, allowMalformed: true);
      }
    }
    if (msg.isEmpty) {
      // 空串会变成空 toast / 空错误页，所以回填可诊断信息。
      final diagnostics =
          '$missingMsgPrefix (grpc-status=${status ?? '缺失'}, '
          'code=${code ?? '-'}, http=${httpStatus ?? '-'}, '
          'len=${bodyLength ?? 0})';
      return (code: code, msg: diagnostics, fromServer: false);
    }
    return (code: code, msg: msg, fromServer: true);
  }

  static final options = Options(
    contentType: 'application/grpc',
    responseType: ResponseType.bytes,
  );

  static Uint8List compressProtobuf(Uint8List proto) {
    final compress = proto.length > _gzipMinLength;
    if (compress) {
      proto = const GZipEncoder().encodeBytes(proto);
    }
    return Uint8List(5 + proto.length)
      ..[0] = compress ? 1 : 0
      ..buffer.asByteData(1, 4).setInt32(0, proto.length, Endian.big)
      ..setAll(5, proto);
  }

  static Uint8List decompressProtobuf(Uint8List data) {
    final length = ByteData.sublistView(data, 1, 5).getInt32(0, Endian.big);

    if (data[0] == 1) {
      return Request.gzip.convert(Uint8List.sublistView(data, 5, length + 5))
          as Uint8List;
    } else {
      return Uint8List.sublistView(data, 5, length + 5);
    }
  }

  static LoadingState<T> _parse<T>((Uint8List, T Function(Uint8List)) args) {
    try {
      final data = decompressProtobuf(args.$1);
      final grpcResponse = args.$2(data);
      return Success(grpcResponse);
    } catch (e) {
      return Error(e.toString());
    }
  }

  static Future<LoadingState<T>> request<T extends GeneratedMessage>(
    String url,
    GeneratedMessage request,
    T Function(Uint8List) grpcParser, {
    bool isolate = false,
    Account? account,
    AccountType? accountType,
  }) async {
    assert(account == null || accountType == null);
    // options 是共享常量对象，带账号时必须 per-request 复制，避免 extra 泄漏到其它调用
    final requestOptions = account == null && accountType == null
        ? options
        : options.copyWith(
            extra: {'account': account ?? Accounts.get(accountType!)},
          );
    final Response<Uint8List> response;
    try {
      response = await client().post<Uint8List>(
        HttpString.appBaseUrl + url,
        data: compressProtobuf(request.writeToBuffer()),
        options: requestOptions,
      );
    } on DioException catch (e) {
      // 直接打 `dio`（而不是 `Request().post`）后，DioException 不再被折成伪
      // Response，必须在这里落成 [Error]，否则调用方只会遇到未处理的异步异常。
      // 文案取「HTTP 码 → 风控/限流文案」这一层，与 `dioErrorResponse` 的首选一致。
      return Error(
        errorMessage(e.response?.statusCode) ?? e.message ?? e.type.name,
        code: e.response?.statusCode,
      );
    }

    // 响应体是 bytes（`options.responseType`），只剩「服务端把错误编进 details-bin」
    // 与「响应根本不是 gRPC 帧」两种形态；旧实现里 `Request().post` 会把 DioException
    // 折成 Map 伪 Response，那条路径已被上面的 `on DioException` 接管。

    // 状态头一律用多值头安全的 [singleHeaderValue] 取，且整个判定都待在 try 里：
    // `Headers.value` 在多值头时抛异常，抛出点若在 try 外，Future 会以裸异常结束
    // 而不是返回 [Error]（调用方只 pattern-match Success ⇒ 页面停在 loading）。
    try {
      final status = singleHeaderValue(response.headers, 'Grpc-Status');
      if (status == '0') {
        final data = response.data;
        if (data is Uint8List) {
          if (isolate && data.length > _isolateSize) {
            return await compute(_parse, (data, grpcParser));
          }
          return _parse((data, grpcParser));
        } else {
          return Error('grpc: ${data.runtimeType} is not Uint8List');
        }
      } else {
        final parsed = parseStatus(
          status: status,
          detailsBin: singleHeaderValue(
            response.headers,
            'Grpc-Status-Details-Bin',
          ),
          httpStatus: response.statusCode,
          bodyLength: response.data?.length,
        );
        return Error(parsed.msg, code: parsed.code);
      }
    } catch (e) {
      return Error(e.toString());
    }
  }

  // static Future playerOnline({
  //   int aid = 0,
  //   int cid = 0,
  // }) {
  //   return _request(
  //       GrpcUrl.playerOnline,
  //       PlayerOnlineReq(aid: Int64(aid), cid: Int64(cid), playOpen: true),
  //       PlayerOnlineReply.fromBuffer,
  //       onSuccess: (response) => response.totalNumberText);
  // }

  // static Future popular(int idx) {
  //   return _request(GrpcUrl.popular, PopularResultReq(idx: Int64(idx)),
  //       PopularReply.fromBuffer, onSuccess: (response) {
  //     response.items.retainWhere((item) => item.smallCoverV5.base.goto == 'av');
  //     return {'status': true, 'data': response.items};
  //   });
  // }
}
