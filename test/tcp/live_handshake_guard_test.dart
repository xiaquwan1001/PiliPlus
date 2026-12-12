import 'dart:convert';
import 'dart:typed_data';

import 'package:piliplusplus/tcp/live.dart';
import 'package:flutter_test/flutter_test.dart';

/// 帧构造：`totalSize/headerSize` 由 [PackageHeader.toBytes] 自动写入。
Uint8List frame(int op, [List<int> body = const []]) =>
    (BytesBuilder()
          ..add(
            PackageHeader(protocolVer: 1, operationCode: op, seq: 1).toBytes(
              body.length,
            ),
          )
          ..add(body))
        .toBytes();

/// 帧构造：头里的 `totalSize/headerSize` 由调用方随意指定（用来造坏帧）。
Uint8List lyingFrame({
  required int totalSize,
  required int headerSize,
  required int op,
  List<int> body = const [],
  int protocolVer = 1,
  int seq = 1,
}) {
  final header = ByteData(0x10)
    ..setUint32(0, totalSize, Endian.big)
    ..setUint16(4, headerSize, Endian.big)
    ..setUint16(6, protocolVer, Endian.big)
    ..setUint32(8, op, Endian.big)
    ..setUint32(12, seq, Endian.big);
  return Uint8List.fromList([...header.buffer.asUint8List(), ...body]);
}

Uint8List jsonFrame(int op, Object? body) => frame(
  op,
  body == null ? const [] : utf8.encode(jsonEncode(body)),
);

/// B1-05 / B1-06 / B1-07：弹幕帧的协议边界守卫。
///
/// 三条都是「坏字节进、静默丢消息出」的同一类缺陷，必须用**真实构造的坏帧
/// 字节**驱动（不是只断言「不抛」）：
/// - B1-05：帧头守卫写成 `< 10`，但 `seq` 在 offset 12 读 4 字节 ⇒ 10–15
///   字节的帧抛 RangeError，且抛出点在 `_processingData` 的 try 之外；
/// - B1-06：`_processingData` 的 try 覆盖了 listener 循环与递归 ⇒ 一个坏子包
///   吞掉同帧后续整批弹幕；
/// - B1-07：`op=8` 的 `code` 只认 `int`，`"-101"`/缺失/body 解不开一律被当成
///   「认证成功」⇒ token 失效被掩盖到 75s watchdog。
///
/// 阴性对照见 REPORT-L-tcp-live.md：把守卫改回 `< 10`、把 `_processingData`
/// 的 try 合并回整帧、把 `_authCode` 改回 `case final int code`，对应用例必红。
void main() {
  late LiveMessageStream stream;
  late List<dynamic> delivered;

  setUp(() {
    delivered = [];
    stream = LiveMessageStream(
      streamToken: 'token',
      roomId: 1,
      uid: 2,
      servers: const [],
      toast: (_) {},
    )..addEventListener(delivered.add);
  });

  tearDown(() => stream.close());

  group('B1-05 帧头守卫：10–15 字节的帧不再抛 RangeError', () {
    test('长度 10–15 的帧被判为坏帧，且异常不再逸出 onData', () {
      for (var len = 10; len < 16; len++) {
        final bad = Uint8List(len);
        expect(
          PackageHeaderRes.fromBytesData(bad),
          isNull,
          reason: '$len 字节帧读不出 seq，必须返回 null 而不是抛 RangeError',
        );
        expect(
          () => stream.onData(bad),
          returnsNormally,
          reason: '$len 字节帧在旧实现里把 RangeError 抛到了帧回调之外',
        );
      }
      expect(delivered, isEmpty, reason: '坏帧不得投递给任何 listener');
    });

    test('守卫不是恒 null：16 字节的合法空 body 帧照常解析', () {
      final header = PackageHeaderRes.fromBytesData(frame(5));
      expect(header, isNotNull);
      expect(header!.totalSize, 0x10);
      expect(header.headerSize, 0x10);
      expect(header.operationCode, 5);
    });

    test('头长与总长自相矛盾（headerSize<16 / totalSize<headerSize）的帧被丢弃', () {
      final shortHeader = lyingFrame(
        totalSize: 32,
        headerSize: 8,
        op: 5,
        body: utf8.encode('{"cmd":"DANMU_MSG"}'),
      );
      expect(PackageHeaderRes.fromBytesData(shortHeader), isNull);

      final totalBelowHeader = lyingFrame(
        totalSize: 8,
        headerSize: 16,
        op: 5,
        body: const [],
      );
      expect(PackageHeaderRes.fromBytesData(totalBelowHeader), isNull);
      expect(() => stream.onData(shortHeader), returnsNormally);
      expect(() => stream.onData(totalBelowHeader), returnsNormally);
      expect(delivered, isEmpty);
    });

    test('帧头自称的 totalSize 超过实收字节：不越界 sublistView，也不投递', () {
      final truncated = lyingFrame(
        totalSize: 4096,
        headerSize: 0x10,
        op: 5,
        body: utf8.encode('{"cmd":"DANMU_MSG"}'),
      );
      expect(() => stream.onData(truncated), returnsNormally);
      expect(delivered, isEmpty);
    });
  });

  group('B1-06 子包隔离：坏子包不吞同帧后续弹幕', () {
    test('同帧首包 body 不是 JSON ⇒ 后续子包仍然投递', () {
      final bad = frame(5, utf8.encode('not-json'));
      final good = jsonFrame(5, {'cmd': 'GIFT'});
      final wholeFrame = Uint8List.fromList([...bad, ...good]);

      expect(() => stream.onData(wholeFrame), returnsNormally);
      expect(
        delivered,
        hasLength(1),
        reason: '旧实现的 catch 覆盖了递归点，坏子包会把同帧剩余弹幕整批吞掉',
      );
      expect((delivered.single as Map)['cmd'], 'GIFT');
    });

    test('一个 listener 抛错 ⇒ 其它 listener 仍收到同一帧的消息', () {
      final seen = <dynamic>[];
      // 先注册会抛的（旧实现里它让整个 listener 循环中断）
      stream.addEventListener((_) => throw StateError('listener boom'));
      stream.addEventListener(seen.add);

      expect(
        () => stream.onData(jsonFrame(5, {'cmd': 'DANMU_MSG'})),
        returnsNormally,
      );
      expect(
        seen,
        hasLength(1),
        reason: 'listener 的 try 必须逐个包，否则一个页面的回调让所有人丢消息',
      );
      expect((seen.single as Map)['cmd'], 'DANMU_MSG');
    });
  });

  group('B1-07 op=8 认证回包：code 取不到不是认证成功', () {
    test('parseAuthCode 认 int / num / 数字字符串，其余返回 null', () {
      expect(parseAuthCode(0), 0);
      expect(parseAuthCode(-101), -101);
      expect(parseAuthCode(-101.0), -101);
      expect(parseAuthCode('0'), 0);
      expect(parseAuthCode(' -111 '), -111);
      expect(parseAuthCode('abc'), isNull);
      expect(parseAuthCode(null), isNull);
      expect(parseAuthCode(true), isNull);
    });

    test('code 是字符串 "-101" ⇒ 触发 token 失效回调，而不是当成功', () {
      final codes = <int>[];
      final toasts = <String>[];
      final s = LiveMessageStream(
        streamToken: 'old',
        roomId: 1,
        uid: 2,
        servers: const [],
        toast: toasts.add,
      )..onAuthFailed = codes.add;
      addTearDown(s.close);

      s.onData(jsonFrame(8, {'code': '-101'}));

      expect(codes, [-101], reason: '字符串 code 在旧实现里被当成 null=成功');
      expect(toasts, ['弹幕连接认证失败']);
      expect(s.reconnectAttempt, 0, reason: 'token 失效不消耗重连预算');
    });

    test('code 缺失 / body 解不开 ⇒ 按断开处理（进重连预算），绝不当成功', () {
      final codes = <int>[];
      final noCode = LiveMessageStream(
        streamToken: 'old',
        roomId: 1,
        uid: 2,
        servers: const [],
        toast: (_) {},
      )..onAuthFailed = codes.add;
      addTearDown(noCode.close);
      noCode.onData(jsonFrame(8, {'message': 'ok'}));
      expect(codes, isEmpty);
      expect(noCode.lastDisconnectReason, contains('不可解析'));
      expect(noCode.reconnectAttempt, 1, reason: '解析不出的认证回包必须走重连');

      final garbageBody = LiveMessageStream(
        streamToken: 'old',
        roomId: 1,
        uid: 2,
        servers: const [],
        toast: (_) {},
      );
      addTearDown(garbageBody.close);
      garbageBody.onData(frame(8, utf8.encode('oops')));
      expect(garbageBody.lastDisconnectReason, contains('不可解析'));
      expect(garbageBody.reconnectAttempt, 1);
    });

    test('非 token 类非 0 code（含 num）⇒ 普通断开，不放弃也不当成功', () {
      final codes = <int>[];
      final s = LiveMessageStream(
        streamToken: 'old',
        roomId: 1,
        uid: 2,
        servers: const [],
        toast: (_) {},
      )..onAuthFailed = codes.add;
      addTearDown(s.close);

      s.onData(jsonFrame(8, {'code': 1.0}));
      expect(codes, isEmpty, reason: '非 token 类失败不该作废凭证');
      expect(s.lastDisconnectReason, contains('code=1'));
      expect(s.reconnectAttempt, 1);
    });

    test('code 为 0 ⇒ 认证成功：不回调、不记断开（守卫不是恒失败）', () {
      final codes = <int>[];
      final s = LiveMessageStream(
        streamToken: 'ok',
        roomId: 1,
        uid: 2,
        servers: const [],
        toast: (_) {},
      )..onAuthFailed = codes.add;
      addTearDown(s.close);

      s.onData(jsonFrame(8, {'code': 0, 'message': 'ok'}));
      expect(codes, isEmpty);
      expect(s.lastDisconnectReason, isNull);
      expect(s.reconnectAttempt, 0);
    });
  });
}
