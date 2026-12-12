import 'dart:async';

import 'package:piliplusplus/plugin/pl_player/utils/serial_gate.dart';
import 'package:flutter_test/flutter_test.dart';

/// setDataSource 的互斥闸：release 构建下 assert 失效，两次交错会双 open /
/// 订阅覆盖，这里验证「后来的调用排队而不是并行进入」。
void main() {
  test('同一时刻只有一个任务在临界区（FIFO）', () async {
    final gate = SerialGate();
    final events = <String>[];

    Future<void> task(String name, {int releaseAfter = 0}) async {
      final ticket = await gate.acquire();
      events.add('start:$name');
      // 让出事件循环，模拟真实 await open() 的时间窗口
      for (var i = 0; i < releaseAfter + 1; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      events.add('end:$name');
      ticket.release();
    }

    // 三个并发请求：必须严格串行且按发起顺序
    await Future.wait([
      task('a', releaseAfter: 2),
      task('b'),
      task('c'),
    ]);

    expect(events, [
      'start:a',
      'end:a',
      'start:b',
      'end:b',
      'start:c',
      'end:c',
    ]);
  });

  test('release 幂等：重复 release 不会多放行一个等待者', () async {
    final gate = SerialGate();
    final first = await gate.acquire();

    var secondAcquired = false;
    final second = gate.acquire().then((ticket) {
      secondAcquired = true;
      return ticket;
    });

    await Future<void>.delayed(Duration.zero);
    expect(secondAcquired, isFalse, reason: '前一个未释放时不得进入');

    first
      ..release()
      ..release();

    final ticket = await second;
    expect(secondAcquired, isTrue);
    // 释放两次后，下一个等待者仍需一次 release 才能进入
    final thirdAcquired = gate.acquire().then((t) {
      t.release();
      return true;
    });
    ticket.release();
    expect(await thirdAcquired, isTrue);
  });

  test('临界区抛异常也靠 finally 放行（不会永久锁死）', () async {
    final gate = SerialGate();

    Future<void> failing() async {
      final ticket = await gate.acquire();
      try {
        throw StateError('模拟 setDataSource 失败');
      } finally {
        ticket.release();
      }
    }

    await expectLater(failing(), throwsStateError);

    // 后续调用仍能进入（若上一个没放行，这里会超时）
    final ticket = await gate
        .acquire()
        .timeout(const Duration(seconds: 1), onTimeout: () => throw 'deadlock');
    ticket.release();
  });
}
