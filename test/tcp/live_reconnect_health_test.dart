import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/models_new/live/live_dm_info/data.dart';
import 'package:piliplusplus/models_new/live/live_dm_info/host_list.dart';
import 'package:piliplusplus/pages/live_room/controller.dart';
import 'package:piliplusplus/tcp/live.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';

/// 本机假弹幕服务：`op=7` 认证包回 `op=8 code=0`，`op=2` 心跳包回 `op=3`，
/// 并可按连接号指定「认证后多久被踢」。
class _FakeLiveServer {
  _FakeLiveServer({required this.lifetimeOf});

  /// 第 [connection] 条（从 1 开始）连接在认证回包后存活多久；null = 一直开着
  final Duration? Function(int connection) lifetimeOf;

  late final HttpServer _server;
  final List<WebSocket> sockets = [];
  final List<Timer> _killTimers = [];
  int connections = 0;

  /// 静默发帧：客户端与本端的 `add` 会并发。客户端 `close()`（用例 tearDown
  /// 里的 `stream.close()`、或重连 teardown）之后仍在途的心跳帧会走到下面
  /// 的 socket 回调，此刻本端 socket 已关，裸 `add` 抛
  /// `Bad state: StreamSink is closed`；该异常在 stream 回调里逸出会被
  /// flutter_test 直接记成用例失败，**尽管断言早已全部通过**
  /// （`audit/b9-f2` 两次红的 run `48786618418`、`48793667674` 末尾都是这一条，
  /// 栈顶为 `_FakeLiveServer.start.<fn>.<fn>` 的 `add` 行）。
  /// 对端先关不是用例失败条件，所以假服务端一律经此发帧。
  static void _send(WebSocket socket, Uint8List frame) {
    try {
      socket.add(frame);
    } catch (_) {}
  }

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((request) async {
      connections++;
      final index = connections;
      final socket = await WebSocketTransformer.upgrade(request);
      sockets.add(socket);
      socket.listen((data) {
        final bytes = Uint8List.fromList(data as List<int>);
        if (bytes.length < 0x10) return;
        final op = ByteData.sublistView(bytes).getUint32(8, Endian.big);
        if (op == 7) {
          _send(socket, _frame(8, {'code': 0, 'message': 'ok'}));
        } else {
          // 心跳回包：让「存活 ≥ 心跳间隔」的连接表现出真实服务端的帧流
          _send(socket, _frame(3, null));
        }
      });
      if (lifetimeOf(index) case final lifetime?) {
        _killTimers.add(
          Timer(lifetime, () {
            try {
              socket.close();
            } catch (_) {}
          }),
        );
      }
    });
  }

  String get url => 'ws://127.0.0.1:${_server.port}/sub';

  Future<void> stop() async {
    for (final timer in _killTimers) {
      timer.cancel();
    }
    for (final socket in sockets) {
      try {
        await socket.close();
      } catch (_) {}
    }
    await _server.close(force: true);
  }

  static Uint8List _frame(int op, Object? body) {
    final payload = body == null
        ? const <int>[]
        : utf8.encode(jsonEncode(body));
    return (BytesBuilder()
          ..add(
            PackageHeader(protocolVer: 1, operationCode: op, seq: 1).toBytes(
              payload.length,
            ),
          )
          ..add(payload))
        .toBytes();
  }
}

Future<void> pumpUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 10),
  String? reason,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('等不到条件成立（${reason ?? 'condition'}），超时 $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// B1-04 / B1-12 / F1-07：重连计数的健康判据 + 放弃后的回流。
///
/// B1-04：旧实现只要 `op=8` 认证回包到达就 `_reconnectAttempt = 0`，于是
/// 「服务端认证通过后立刻踢掉」的连接会退化成无限 1s 重连、永不触发
/// `maxReconnectAttempts`。健康判据改成「建连起存活 ≥ 一个心跳间隔」。
/// B1-12 / F1-07：放弃重连时提示绕过注入的 `toast`，且 `_msgStream` 不复位
/// ⇒ 页面再也建不起连接。
///
/// 阴性对照见 REPORT-L-tcp-live.md：把清零点移回 `_heartBeat`（认证回包处），
/// 短命连接用例必红；把 `onTerminated` 那次调用删掉，页面的重建用例必红。
void main() {
  group('B1-04 健康判据（纯函数）', () {
    final connectedAt = DateTime(2026, 12, 11, 12);

    test('存活时长满一个心跳间隔才算健康', () {
      const interval = Duration(seconds: 30);
      expect(
        isHealthyConnection(connectedAt, connectedAt, interval),
        isFalse,
        reason: '刚连上（认证回包刚到）不算健康',
      );
      expect(
        isHealthyConnection(
          connectedAt,
          connectedAt.add(const Duration(milliseconds: 200)),
          interval,
        ),
        isFalse,
        reason: '连上 200ms 就被断的连接不能清零重连计数',
      );
      expect(
        isHealthyConnection(
          connectedAt,
          connectedAt.add(const Duration(milliseconds: 29999)),
          interval,
        ),
        isFalse,
      );
      expect(
        isHealthyConnection(connectedAt, connectedAt.add(interval), interval),
        isTrue,
      );
      expect(
        isHealthyConnection(
          connectedAt,
          connectedAt.add(const Duration(minutes: 5)),
          interval,
        ),
        isTrue,
      );
    });

    test('心跳间隔默认 30s，且可按实例注入（健康门槛与心跳频率同源）', () {
      final defaults = LiveMessageStream(
        streamToken: 't',
        roomId: 1,
        uid: 2,
        servers: const [],
      );
      addTearDown(defaults.close);
      expect(defaults.heartbeatInterval, const Duration(seconds: 30));

      final injected = LiveMessageStream(
        streamToken: 't',
        roomId: 1,
        uid: 2,
        servers: const [],
        heartbeatInterval: const Duration(milliseconds: 120),
      );
      addTearDown(injected.close);
      expect(injected.heartbeatInterval, const Duration(milliseconds: 120));
    });
  });

  group('B1-04 / B1-12「连上就被断」不再无限重连', () {
    test('每条连接活不过心跳间隔 ⇒ 计数递增到上限后放弃，提示走注入出口', () async {
      final server = _FakeLiveServer(
        // 认证通过 60ms 后就被踢：比心跳间隔（1s）短得多
        lifetimeOf: (_) => const Duration(milliseconds: 60),
      );
      await server.start();
      addTearDown(server.stop);

      final toasts = <String>[];
      var terminated = 0;
      final stream = LiveMessageStream(
        streamToken: 'token',
        roomId: 1,
        uid: 2,
        servers: [server.url],
        heartbeatInterval: const Duration(seconds: 1),
        watchdogInterval: const Duration(milliseconds: 50),
        maxReconnectAttempts: 2,
        toast: toasts.add,
      )..onTerminated = () => terminated++;
      addTearDown(stream.close);

      await stream.init();
      // 首次连接 60ms 后被踢：旧实现在认证回包处清零，这里会一直是 0
      await pumpUntil(
        () => stream.reconnectAttempt == 1,
        reason: '短命连接必须让重连计数递增',
      );
      expect(terminated, 0);

      await pumpUntil(
        () => terminated > 0,
        timeout: const Duration(seconds: 8),
        reason: '计数达上限必须放弃重连',
      );

      expect(
        server.connections,
        3,
        reason: '1 次首连 + maxReconnectAttempts(2) 次重连，之后不再发起',
      );
      expect(stream.reconnectAttempt, 3);
      expect(terminated, 1, reason: '放弃时必须通知页面一次（F1-07）');
      expect(
        toasts,
        contains('弹幕连接已断开，重连失败'),
        reason: '放弃提示必须走注入的 toast 出口（B1-12）',
      );

      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(server.connections, 3, reason: '放弃后不得再偷偷重连');
    });

    test('存活 ≥ 心跳间隔 ⇒ 重连计数归零（不是永远累积）', () async {
      final server = _FakeLiveServer(
        // 第 1 条连接 60ms 被踢，之后一直存活
        lifetimeOf: (connection) =>
            connection == 1 ? const Duration(milliseconds: 60) : null,
      );
      await server.start();
      addTearDown(server.stop);

      final stream = LiveMessageStream(
        streamToken: 'token',
        roomId: 1,
        uid: 2,
        servers: [server.url],
        heartbeatInterval: const Duration(milliseconds: 250),
        watchdogInterval: const Duration(milliseconds: 50),
        maxReconnectAttempts: 3,
        toast: (_) {},
      );
      addTearDown(stream.close);

      await stream.init();
      await pumpUntil(
        () => stream.reconnectAttempt == 1,
        reason: '第 1 条连接活 60ms < 250ms，必须先累加一个计数',
      );

      await pumpUntil(
        () => server.connections == 2,
        timeout: const Duration(seconds: 4),
        reason: '退避后必须重连',
      );
      await pumpUntil(
        () => stream.reconnectAttempt == 0,
        timeout: const Duration(seconds: 4),
        reason: '第 2 条连接活过一个心跳间隔后必须清零，否则会白白累积到放弃',
      );
      expect(server.connections, 2, reason: '健康连接不需要再重连');
    });
  });

  group('假服务端自身不判假（上面的真 Timer flake 根因回归）', () {
    test('「sink 已关」窗口里发帧不抛：裸 add 抛，_send 不抛', () async {
      final server = _FakeLiveServer(lifetimeOf: (_) => null);
      await server.start();
      addTearDown(server.stop);

      final client = await WebSocket.connect(server.url);
      addTearDown(client.close);
      await pumpUntil(() => server.sockets.isNotEmpty, reason: '握手完成');
      final socket = server.sockets.single;

      // 复刻真实 flake 的那个窗口：本端 `close()` 已经关掉 sink，到对端的
      // 关闭握手还没走完（`readyState` 尚未到 closed），此时仍在途的心跳帧
      // 走到 socket 回调里 `add` 就抛 `Bad state: StreamSink is closed`。
      socket.close();
      expect(
        () => socket.add(_FakeLiveServer._frame(3, null)),
        throwsStateError,
        reason: '若不是这个窗口，下面的静默发送就证明不了东西',
      );
      expect(
        () => _FakeLiveServer._send(socket, _FakeLiveServer._frame(3, null)),
        returnsNormally,
        reason: '假服务端不得因连接正在关而把用例判假',
      );
    });
  });

  group('F1-07 / B1-12 页面侧：终止回流与提示出口', () {
    late Directory tempDir;

    setUpAll(() async {
      tempDir = await Directory.systemTemp.createTemp(
        'piliplus-dm-terminated-',
      );
      Hive.init(tempDir.path);
      GStorage.setting = await Hive.openBox('setting');
      GStorage.video = await Hive.openBox('video');
      GStorage.localCache = await Hive.openBox('localCache');
      Get.testMode = true;
    });

    tearDownAll(() async {
      await Hive.close();
      await Directory(tempDir.path).delete(recursive: true);
    });

    test('onTerminated ⇒ _msgStream 作废，下一次 startLiveMsgStream 能重新建连', () async {
      Get.routing.update((routing) => routing.args = 12345);
      final controller = LiveRoomController('dm-terminated');
      addTearDown(controller.stopLiveMsgStream);

      var fetches = 0;
      controller.dmTokenFetcher = ({required Object roomId}) async {
        fetches++;
        return Success(
          LiveDmInfoData(
            token: 'token-$fetches',
            hostList: [HostList(host: '127.0.0.1', wssPort: 1)],
          ),
        );
      };
      controller.dmToast = (_) {};
      controller.messages.add('existing');

      controller.startLiveMsgStream();
      await pumpEventQueue();
      final dead = controller.msgStream!;
      addTearDown(dead.close);

      // 生产接线：initDm 里把 onTerminated 指到页面
      expect(dead.onTerminated, isNotNull, reason: '页面必须订阅终止通知');
      dead.onTerminated!();
      await pumpEventQueue();

      expect(
        controller.msgStream,
        isNull,
        reason: '旧实现只置流内部 _active=false，_msgStream 仍非空 ⇒ 永不重建',
      );

      controller.startLiveMsgStream();
      await pumpEventQueue();
      expect(controller.msgStream, isNotNull, reason: '终止后必须能被重新拉起');
      expect(identical(controller.msgStream, dead), isFalse);

      // 迟到的终止通知（代际已被替换）不得清掉新流
      dead.onTerminated!();
      await pumpEventQueue();
      expect(controller.msgStream, isNotNull);
    });

    test('流层提示走页面注入的 dmToast，不再直辖 SmartDialog（B1-12 接线）', () async {
      Get.routing.update((routing) => routing.args = 12345);
      final controller = LiveRoomController('dm-toast-wiring');
      addTearDown(controller.stopLiveMsgStream);
      controller.dmTokenFetcher = ({required Object roomId}) async => Success(
        LiveDmInfoData(
          token: 'token',
          hostList: [HostList(host: '127.0.0.1', wssPort: 1)],
        ),
      );
      final toasts = <String>[];
      controller.dmToast = toasts.add;
      controller.messages.add('existing');

      controller.startLiveMsgStream();
      await pumpEventQueue();
      final stream = controller.msgStream!;
      addTearDown(stream.close);

      // 放弃重连/认证失败的提示都经由这条出口，页面注入的 toast 必须接上去：
      // 旧实现里流内部直辖 `SmartDialog.showToast`，注入的 dmToast 收不到。
      stream.toast('弹幕连接已断开，重连失败');
      expect(toasts, ['弹幕连接已断开，重连失败']);
    });
  });
}
