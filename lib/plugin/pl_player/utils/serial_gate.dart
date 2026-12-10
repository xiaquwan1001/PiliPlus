import 'dart:async';

/// FIFO 串行闸：同一时刻只允许一个任务进入临界区。
///
/// `PlPlayerController.setDataSource` 之前只有 `bool _processing` + `assert`，
/// release 构建下 assert 失效 ⇒ 两次 `setDataSource` 交错执行（双 `open`、
/// 事件订阅被覆盖、`_videoController` 泄漏）。这里用 Future 链做互斥，
/// 后来的调用排队而不是被丢弃（被丢弃会留下「页面已换而画面未换」）。
///
/// 用法：
/// ```dart
/// final ticket = await gate.acquire();
/// try { ... } finally { ticket.release(); }
/// ```
class SerialGate {
  Future<void> _tail = Future<void>.value();

  /// 排队进入临界区；返回的 ticket 释放后下一个等待者才会进入。
  Future<SerialGateTicket> acquire() {
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    return previous.then((_) => SerialGateTicket._(done));
  }
}

/// [SerialGate.acquire] 的凭据，`release()` 幂等。
class SerialGateTicket {
  SerialGateTicket._(this._done);

  final Completer<void> _done;
  bool _released = false;

  void release() {
    if (_released) return;
    _released = true;
    _done.complete();
  }
}
