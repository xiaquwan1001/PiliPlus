import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:piliplusplus/http/init.dart';
import 'package:piliplusplus/services/logger.dart';
import 'package:flutter/foundation.dart' show kDebugMode, visibleForTesting;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// 重连退避：第 [attempt] 次（从 1 开始）重连前的等待时长，1s 起步翻倍、封顶 30s
@visibleForTesting
Duration reconnectDelay(int attempt) {
  const baseMs = 1000;
  const maxMs = 30000;
  if (attempt <= 1) return const Duration(milliseconds: baseMs);
  final ms = baseMs << (attempt - 1 > 5 ? 5 : attempt - 1);
  return Duration(milliseconds: ms > maxMs ? maxMs : ms);
}

class PackageHeader {
  final int protocolVer;
  final int operationCode;
  final int seq;

  @override
  String toString() {
    return 'PackageHeader{protocolVer: $protocolVer, operationCode: $operationCode, seq: $seq}';
  }

  const PackageHeader({
    required this.protocolVer,
    required this.operationCode,
    required this.seq,
  });

  Uint8List toBytes(int contentSize) {
    final bytes = ByteData(0x10)
      ..setInt32(0, 0x10 + contentSize, Endian.big)
      ..setInt16(4, 0x10, Endian.big)
      ..setInt16(6, protocolVer, Endian.big)
      ..setInt32(8, operationCode, Endian.big)
      ..setInt32(12, seq, Endian.big);
    return bytes.buffer.asUint8List();
  }
}

class PackageHeaderRes extends PackageHeader {
  PackageHeaderRes({
    required this.totalSize,
    required this.headerSize,
    required super.protocolVer,
    required super.operationCode,
    required super.seq,
  });
  final int totalSize;
  final int headerSize;

  /// 固定头长度：`totalSize(4) + headerSize(2) + protocolVer(2)`
  /// `+ operationCode(4) + seq(4)`，即 [seq] 读完至少需要 16 字节。
  static const int fixedHeaderSize = 0x10;

  /// 解析帧头。**任何**输入都不抛异常：不足 [fixedHeaderSize]、头长越界
  /// （`headerSize < 16` 或超出实际字节）以及 `totalSize < headerSize` 的帧
  /// 一律返回 null。
  ///
  /// 旧实现的守卫只挡 `< 10`，10–15 字节的帧在 `getUint32(12)` 处抛
  /// RangeError；而调用点在 `_processingData` 的 try 之外（`onData` 顶部），
  /// 异常直接逸出帧回调（B1-05）。
  ///
  /// `totalSize > data.length` 不在此处判：多子包帧的首包总长本来就小于整帧，
  /// 截断判定只能由拿到子包切片的 `_processingData` 做。
  static PackageHeaderRes? fromBytesData(Uint8List data) {
    if (data.length < fixedHeaderSize) {
      logger.w('数据不足以解析PackageHeader: len=${data.length} < $fixedHeaderSize');
      return null;
    }
    final byteData = ByteData.sublistView(data);

    final totalSize = byteData.getUint32(0, Endian.big);
    final headerSize = byteData.getUint16(4, Endian.big);
    final protocolVer = byteData.getUint16(6, Endian.big);
    final operationCode = byteData.getUint32(8, Endian.big);
    final seq = byteData.getUint32(12, Endian.big);

    // 头长必须容得下固定头、也不能超出实际收到的字节；总长必须覆盖头。
    // 否则后续 `[]`/`sublistView` 会抛 RangeError（越界点在原实现的 try 之外）。
    if (headerSize < fixedHeaderSize || headerSize > data.length) {
      logger.w(
        'PackageHeader 头长非法: headerSize=$headerSize len=${data.length}',
      );
      return null;
    }
    if (totalSize < headerSize) {
      logger.w(
        'PackageHeader 总长非法: totalSize=$totalSize headerSize=$headerSize',
      );
      return null;
    }

    return PackageHeaderRes(
      totalSize: totalSize,
      headerSize: headerSize,
      protocolVer: protocolVer,
      operationCode: operationCode,
      seq: seq,
    );
  }

  @override
  String toString() {
    return 'PackageHeaderRes{totalSize: $totalSize, headerSize: $headerSize, protocolVer: $protocolVer, operationCode: $operationCode, seq: $seq}';
  }
}

abstract class Message {
  String toJsonStr();
}

class AuthMessage implements Message {
  int roomid;
  int uid;
  int protover;
  String platform;
  int type;
  String key;

  AuthMessage({
    required this.roomid,
    required this.uid,
    required this.protover,
    required this.platform,
    required this.type,
    required this.key,
  });

  @override
  String toJsonStr() {
    final message = {
      'roomid': roomid,
      'uid': uid,
      'protover': protover,
      'platform': platform,
      'type': type,
      'key': key,
    };
    return jsonEncode(message);
  }
}

abstract class AbstractPackage<T> {
  PackageHeader header;
  T body;
  Uint8List marshal();
  AbstractPackage({required this.header, required this.body});
}

//认证包
class AuthPackage extends AbstractPackage<Message> {
  AuthPackage({required super.header, required super.body});

  @override
  Uint8List marshal() {
    final json = utf8.encode(body.toJsonStr());
    final buffer = BytesBuilder()
      ..add(header.toBytes(json.length))
      ..add(json);
    return buffer.toBytes();
  }
}

//心跳包
class HeartbeatPackage extends AbstractPackage<dynamic> {
  HeartbeatPackage({required super.header, super.body});

  @override
  Uint8List marshal() {
    return header.toBytes(0);
  }
}

/// 连接是否「真的连上了」：从建连起存活满一个心跳间隔才算健康。
///
/// 服务端对登录态/风控失败的连接会**先回认证包再立刻断开**，旧实现以
/// 「认证回包到达」为健康标志并清零重连计数 ⇒ 「连上即被断」退化成无限 1s
/// 重连、永不触发 [LiveMessageStream.maxReconnectAttempts]（B1-04）。
@visibleForTesting
bool isHealthyConnection(
  DateTime connectedAt,
  DateTime now,
  Duration heartbeatInterval,
) => now.difference(connectedAt) >= heartbeatInterval;

/// `op=8` 认证回包里 `code` 无法解析成整数时的哨兵值。
///
/// 旧实现只认 `int`，`"-101"`/缺失/body 解不开一律得到 null，而 null 被当成
/// 「认证成功」⇒ token 失效被掩盖到 watchdog 超时（B1-07）。哨兵取非 0 且
/// 不在 [LiveMessageStream.tokenInvalidCodes] 里，因此走「普通断开 + 重连预算」。
const int unparsableAuthCode = -1;

/// 把 `op=8` 回包里的 `code` 归一成 int：服务端实际发过 int / num / 数字字符串。
/// 解析不出返回 null（调用方转 [unparsableAuthCode]，不得当成功）。
@visibleForTesting
int? parseAuthCode(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

class LiveMessageStream {
  String streamToken;
  int roomId, uid;
  List<String> servers;
  final List<void Function(dynamic obj)> _eventListeners = [];
  LiveMessageStream({
    required this.streamToken,
    required this.roomId,
    required this.uid,
    required this.servers,
    this.heartbeatTimeout = _defaultHeartbeatTimeout,
    this.handshakeTimeout = _defaultHandshakeTimeout,
    this.maxReconnectAttempts = _defaultMaxReconnectAttempts,
    this.toast = SmartDialog.showToast,
    this.heartbeatInterval = _defaultHeartbeatInterval,
    this.watchdogInterval = _defaultWatchdogInterval,
  });

  static final _zlib = ZLibDecoder();

  bool _active = true;
  WebSocketChannel? _channel;
  StreamSubscription? _socketSubscription;
  Timer? _timer;
  Timer? _reconnectTimer;
  Timer? _watchdogTimer;
  DateTime _lastMessageAt = DateTime.now();

  /// 本次建连的时刻；健康判据 [isHealthyConnection] 的起点（B1-04）
  DateTime _connectedAt = DateTime.now();
  int _reconnectAttempt = 0;
  static const String logTag = "LiveStreamService";

  /// 心跳间隔（服务端 op=8 认证回包后启动），同时是「连上多久才算健康」的门槛
  static const Duration _defaultHeartbeatInterval = Duration(seconds: 30);
  static const Duration _defaultWatchdogInterval = Duration(seconds: 15);

  /// 超过该时长没收到任何帧即判定为半开连接，主动重连（测试可注入短超时）
  static const Duration _defaultHeartbeatTimeout = Duration(seconds: 75);

  /// 单个 host 从发起连接到 WS 升级完成的上限。
  /// 没有它时 `channel.ready` 只能等 OS 的 TCP 重传耗尽（Linux 约 127s），
  /// 这段窗口里 [_watchdogTimer]/[_reconnectTimer] 都还没建，页面内无法自愈。
  static const Duration _defaultHandshakeTimeout = Duration(seconds: 8);

  /// 单次断开后的最大连续重连次数
  static const int _defaultMaxReconnectAttempts = 5;

  /// op=8 认证回包里表示 token 失效的 code（-101 未登录/token 非法、
  /// -111 token 过期、-400 参数或房间非法）：服务端不会再推任何帧，
  /// 只有重新进房换 token 才能恢复 ⇒ 立即停，不消耗重连预算。
  static const Set<int> tokenInvalidCodes = {-101, -111, -400};

  final Duration heartbeatTimeout;

  /// 心跳间隔：既决定心跳发送频率，也是重连计数归零所需的「存活时长」。
  /// 可注入，测试用亚秒级间隔驱动 B1-04 的两种走向。
  final Duration heartbeatInterval;

  /// 存活检测周期（可注入）
  final Duration watchdogInterval;

  /// 单 host 握手超时；一轮连接的时长上限是 `servers.length × handshakeTimeout`
  final Duration handshakeTimeout;
  final int maxReconnectAttempts;

  /// 失败提示出口；测试注入以便在不拉起 UI 的情况下断言“已告知用户”
  final void Function(String message) toast;

  /// 认证失败（token 失效）时的失效通知：页面据此作废缓存的弹幕凭证，
  /// 否则暂停/恢复、二级页返回都会拿同一个死 token 重建连接。
  /// 在 [_onAuthFailure] 里、[toast] 之后调用。
  void Function(int code)? onAuthFailed;

  /// 重连达上限后的终止通知：页面据此作废 [_msgStream]（否则死对象会永久
  /// 挡住重建）。在 [toast] 之后调用，且每次流对象最多一次。
  void Function()? onTerminated;

  /// 最近一次断开的描述（含失败的 host），测试用来断言失败被记录
  @visibleForTesting
  String? get lastDisconnectReason => _lastDisconnectReason;
  String? _lastDisconnectReason;

  /// 连续重连次数（认证回包成功后归零），测试用来断言握手超时进入了重连
  @visibleForTesting
  int get reconnectAttempt => _reconnectAttempt;

  Future<void> init() => _connect();

  AuthPackage _authPackage() => AuthPackage(
    header: const PackageHeader(protocolVer: 1, operationCode: 7, seq: 1),
    body: AuthMessage(
      roomid: roomId,
      uid: uid,
      protover: 3,
      platform: 'web',
      type: 2,
      key: streamToken,
    ),
  );

  /// 顺序遍历 [servers]，每个 host 单独限时 [handshakeTimeout]：
  /// 一个坏 host 最多拖住一轮里的一个超时窗口，失败逐个记下来继续下一个。
  Future<WebSocketChannel> _getSocket() async {
    final failures = <String>[];
    for (final server in servers) {
      WebSocketChannel? channel;
      try {
        channel = WebSocketChannel.connect(Uri.parse(server));
        await channel.ready.timeout(handshakeTimeout);
        return channel;
      } catch (e) {
        failures.add('$server -> $e');
        logger.w("$logTag 握手失败 host=$server timeout=$handshakeTimeout: $e");
        // 超时的 socket 不关会一直挂到 OS 放弃；关掉才能真的离开这个 host
        try {
          channel?.sink.close();
        } catch (_) {}
      }
    }
    throw Exception(
      failures.isEmpty
          ? 'all servers connect failed: no server'
          : 'all servers connect failed: ${failures.join(', ')}',
    );
  }

  Future<void> _connect() async {
    if (!_active) return;

    final WebSocketChannel channel;
    try {
      channel = await _getSocket();
    } catch (e) {
      _onDisconnected("连接失败: $e");
      return;
    }

    if (!_active) {
      if (kDebugMode) logger.i("$logTag init inactive $hashCode");
      channel.sink.close();
      return;
    }

    _channel = channel;
    _lastMessageAt = DateTime.now();
    _connectedAt = _lastMessageAt;
    _socketSubscription = channel.stream.listen(
      onData,
      onDone: () => _onDisconnected('连接已关闭'),
      onError: (Object _) => _onDisconnected('连接出错'),
      cancelOnError: true,
    );
    try {
      channel.sink.add(_authPackage().marshal());
    } catch (e) {
      _onDisconnected("认证包发送失败: $e");
      return;
    }
    _watchdogTimer ??= Timer.periodic(watchdogInterval, _checkAlive);
  }

  /// 收到任何帧 / 存活检测时复核健康：只有建连起存活 ≥ [heartbeatInterval]
  /// 才把重连计数清零。
  ///
  /// 认证回包本身**不**清零（B1-04）：「认证通过后立刻被踢」的连接会一直
  /// 累加计数并在 [maxReconnectAttempts] 后放弃，而不是无限 1s 重连。
  void _noteAlive() {
    if (_reconnectAttempt == 0) return;
    if (!isHealthyConnection(_connectedAt, DateTime.now(), heartbeatInterval)) {
      return;
    }
    _reconnectAttempt = 0;
    if (kDebugMode) {
      logger.i("$logTag 存活 ≥ $heartbeatInterval，重连计数归零 $hashCode");
    }
  }

  /// 心跳 watchdog：半开连接（TCP 还在但服务端不再推数据）不会触发 onDone/onError
  void _checkAlive(Timer timer) {
    if (!_active) {
      timer.cancel();
      _watchdogTimer = null;
      return;
    }
    final now = DateTime.now();
    if (now.difference(_lastMessageAt) > heartbeatTimeout) {
      _onDisconnected('心跳超时');
      return;
    }
    // 安静房间可能长时间没有弹幕帧，存活复核不能只挂在 onData 上
    _noteAlive();
  }

  void _onDisconnected(String reason) {
    _lastDisconnectReason = reason;
    if (!_active) {
      _teardown();
      return;
    }
    if (kDebugMode) logger.i("$logTag 断开 $hashCode: $reason");
    _teardown();
    _scheduleReconnect(reason);
  }

  void _scheduleReconnect(String reason) {
    if (!_active) return;
    _reconnectTimer?.cancel();
    _reconnectAttempt++;
    if (_reconnectAttempt > maxReconnectAttempts) {
      // 放弃重连，不再静默重试；页面需重新进房才能再建立连接。
      // 提示走注入出口（测试可断言、也不绕过页面的统一 toast 皮肤），
      // 再回调 [onTerminated] 让页面把死掉的流对象作废（B1-12 / F1-07）。
      _active = false;
      if (kDebugMode) logger.w("$logTag 重连达上限 $hashCode: $reason");
      _teardown();
      toast('弹幕连接已断开，重连失败');
      onTerminated?.call();
      return;
    }
    final delay = reconnectDelay(_reconnectAttempt);
    if (kDebugMode) {
      logger.i(
        "$logTag ${delay.inMilliseconds}ms 后第 $_reconnectAttempt 次重连 $hashCode: $reason",
      );
    }
    _reconnectTimer = Timer(delay, () {
      _reconnectTimer = null;
      _connect();
    });
  }

  /// 只清连接相关的资源，保留 [_eventListeners]（重连期间页面仍持有本对象）
  void _teardown() {
    _timer?.cancel();
    _timer = null;
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
    _socketSubscription?.cancel();
    _socketSubscription = null;
    _channel?.sink.close();
    _channel = null;
  }

  /// 逐个解析同帧内的子包。隔离粒度是「子包」与「listener」，而不是整帧：
  /// 旧实现的 try 覆盖了 listener 循环与递归，一个坏子包/一个抛异常的 listener
  /// 就吞掉同帧后续整批弹幕（B1-06）。
  @pragma('vm:notify-debugger-on-exception')
  void _processingData(Uint8List data) {
    final subHeader = PackageHeaderRes.fromBytesData(data);
    if (subHeader == null) {
      // 已由 fromBytesData 记日志；剩余字节无法定界，只能丢弃本帧剩余部分
      return;
    }
    if (subHeader.totalSize > data.length) {
      logger.w(
        "$logTag 子包长度越界 totalSize=${subHeader.totalSize} len=${data.length}",
      );
      return;
    }

    if (_eventListeners.isNotEmpty &&
        subHeader.totalSize > subHeader.headerSize) {
      Object? msgBody;
      var decoded = false;
      try {
        msgBody = jsonDecode(
          utf8.decode(
            Uint8List.sublistView(
              data,
              subHeader.headerSize,
              subHeader.totalSize,
            ),
          ),
        );
        decoded = true;
      } catch (e) {
        logger.w(
          "$logTag 子包 body 解析失败 op=${subHeader.operationCode}: $e",
        );
      }
      if (decoded) {
        // 逐个 listener try：一个页面的回调抛错不该让其他订阅者整批丢消息
        for (final f in List<void Function(dynamic)>.of(_eventListeners)) {
          try {
            f(msgBody);
          } catch (e, s) {
            logger.w("$logTag listener 抛错: $e\n$s");
          }
        }
      }
    }

    // 本帧还有后续子包：继续解析（递归点搬出 try，坏子包不再截断整帧）
    if (subHeader.totalSize < data.length) {
      _processingData(Uint8List.sublistView(data, subHeader.totalSize));
    }
  }

  Future<void> _heartBeat() async {
    if (!_active) {
      if (kDebugMode) logger.i("$logTag init heartBeat inactive $hashCode");
      _teardown();
      return;
    }
    if (kDebugMode) logger.i("$logTag 直播间信息流认证成功 $hashCode");
    // 认证回包**不**清零重连计数：健康判据是「存活 ≥ 心跳间隔」，见 [_noteAlive]
    int heartBeatCount = 1;
    _timer ??= Timer.periodic(heartbeatInterval, (timer) {
      if (!_active) {
        if (kDebugMode) logger.i("$logTag heartBeat inactive $hashCode");
        timer.cancel();
        _teardown();
        return;
      }
      if (kDebugMode) logger.i("$logTag heartBeat $hashCode");
      final package = HeartbeatPackage(
        header: PackageHeader(
          protocolVer: 1,
          operationCode: 2,
          seq: heartBeatCount,
        ),
      );
      try {
        _channel?.sink.add(package.marshal());
      } catch (_) {
        timer.cancel();
        _timer = null;
        _onDisconnected('心跳发送失败');
      }
      heartBeatCount++;
    });
  }

  void addEventListener(void Function(dynamic) func) {
    _eventListeners.add(func);
  }

  @pragma('vm:notify-debugger-on-exception')
  void onData(dynamic data) {
    if (data is! Uint8List) {
      logger.w("$logTag 收到非 Uint8List 帧: ${data.runtimeType}");
      return;
    }
    final header = PackageHeaderRes.fromBytesData(data);
    if (header == null) {
      // 坏帧不算「活着」：旧实现无条件刷活跃时间，坏帧/空帧会把半开连接
      // 伪装成健康，watchdog 因此永不超时（B1-05）。
      return;
    }
    _lastMessageAt = DateTime.now();
    _noteAlive();

    //心跳包回复不用处理
    if (header.operationCode == 3) return;
    if (header.operationCode == 8) {
      final code = _authCode(data, header);
      if (code != 0) {
        // token 类失败靠重连恢复不了（服务端换 token 才可能好）；
        // 其余非 0 code（风控/限流、或 code 解析不出的哨兵）按普通断开
        // 走重连预算 —— 绝不能当成认证成功（B1-07）。
        if (tokenInvalidCodes.contains(code)) {
          _onAuthFailure(code);
        } else if (code == unparsableAuthCode) {
          _onDisconnected('认证回包 code 不可解析');
        } else {
          _onDisconnected('认证回包 code=$code');
        }
        return;
      }
      _heartBeat();
    }
    final List<int> decompressedData;
    try {
      switch (header.protocolVer) {
        case 0:
        case 1:
          _processingData(data);
          return;
        case 2:
          decompressedData = _zlib.convert(
            Uint8List.sublistView(data, header.headerSize),
          );
          break;
        case 3:
          decompressedData = Request.brotli.convert(
            Uint8List.sublistView(data, header.headerSize),
          );
        //debugPrint('Body: ${utf8.decode()}');
        default:
          return;
      }
      _processingData(
        decompressedData is Uint8List
            ? decompressedData
            : Uint8List.fromList(decompressedData),
      );
    } catch (e) {
      logger.w("$logTag 帧解压/解析失败 protover=${header.protocolVer}: $e");
    }
  }

  /// op=8 认证回包里的 code（非 0 表示认证被拒）。
  ///
  /// 返回 [unparsableAuthCode] 表示「回包在但 code 读不出来」——那同样不是
  /// 成功：服务端拒认证时也可能发字符串 code 或异常 body（B1-07）。
  int _authCode(Uint8List data, PackageHeaderRes header) {
    try {
      final body = jsonDecode(
        utf8.decode(
          Uint8List.sublistView(data, header.headerSize, header.totalSize),
        ),
      );
      if (body is Map) {
        return parseAuthCode(body['code']) ?? unparsableAuthCode;
      }
    } catch (e) {
      logger.w("$logTag 认证回包 body 解析失败: $e");
    }
    return unparsableAuthCode;
  }

  /// token 失效时服务端不会推送任何帧，等 watchdog 超时再重连会静默 ~6 分钟；
  /// 认证失败必须立即停（不消耗重连配额）并通知上层换 token。
  /// 只对 [tokenInvalidCodes] 生效：其余非 0 code 走 [_onDisconnected]。
  void _onAuthFailure(int code) {
    _active = false;
    logger.w("$logTag 认证失败 $hashCode: code=$code");
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _teardown();
    // 重取与否由页面决定（它会发一条与自身行为一致的提示），
    // 这里只说事实，避免出现「正在重新获取」但实际不重取的文案。
    toast('弹幕连接认证失败');
    onAuthFailed?.call(code);
  }

  void close() {
    // 先置位：在飞的 _connect/重连定时器会看到 false 而不再恢复连接
    _active = false;
    if (kDebugMode) logger.i("$logTag close $hashCode");
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _teardown();
    _eventListeners.clear();
  }
}
