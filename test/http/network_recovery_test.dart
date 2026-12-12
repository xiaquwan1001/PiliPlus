import 'package:piliplusplus/utils/connectivity_utils.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ConnectivityUtils 连通性状态机', () {
    setUp(ConnectivityUtils.resetForTest);
    tearDown(ConnectivityUtils.resetForTest);

    test('断网 → 恢复才算「刚恢复」', () {
      expect(
        ConnectivityUtils.onConnectivityEvent(const [ConnectivityResult.none]),
        isFalse,
      );
      expect(
        ConnectivityUtils.onConnectivityEvent(const [ConnectivityResult.wifi]),
        isTrue,
      );
      // 已经在线后的普通事件不是恢复。
      expect(
        ConnectivityUtils.onConnectivityEvent(const [ConnectivityResult.wifi]),
        isFalse,
      );
    });

    test('WiFi ↔ 蜂窝 不算恢复（但要重建连接池，由接线方保证）', () {
      expect(
        ConnectivityUtils.onConnectivityEvent(const [ConnectivityResult.wifi]),
        isFalse,
      );
      expect(
        ConnectivityUtils.onConnectivityEvent(const [
          ConnectivityResult.mobile,
        ]),
        isFalse,
      );
    });

    test('空列表按断网处理（老版本插件语义）', () {
      expect(ConnectivityUtils.onConnectivityEvent(const []), isFalse);
      expect(
        ConnectivityUtils.onConnectivityEvent(const [ConnectivityResult.wifi]),
        isTrue,
      );
      expect(ConnectivityUtils.isOffline(const []), isTrue);
      expect(
        ConnectivityUtils.isOffline(const [ConnectivityResult.none]),
        isTrue,
      );
      expect(
        ConnectivityUtils.isOffline(const [ConnectivityResult.mobile]),
        isFalse,
      );
    });

    test('多次「none + 非 none」交替时每次都报恢复', () {
      for (var round = 0; round < 3; round++) {
        expect(
          ConnectivityUtils.onConnectivityEvent(const [
            ConnectivityResult.none,
          ]),
          isFalse,
          reason: 'round $round',
        );
        expect(
          ConnectivityUtils.onConnectivityEvent(const [
            ConnectivityResult.mobile,
          ]),
          isTrue,
          reason: 'round $round',
        );
      }
    });
  });

  group('NetworkRecoverySignal', () {
    test('每次恢复推进代次并记录时刻', () {
      final clock = DateTime(2026, 1, 1, 8);
      final signal = NetworkRecoverySignal(clock: () => clock);

      expect(signal.generation, 0);
      expect(signal.lastRecoveredAt, isNull);
      expect(signal.isNewerThan(0), isFalse);

      var notified = 0;
      signal.addListener(() => notified++);

      signal.notifyRecovered();
      expect(signal.generation, 1);
      expect(signal.lastRecoveredAt, clock);
      expect(signal.isNewerThan(0), isTrue);
      expect(signal.isNewerThan(1), isFalse);
      expect(notified, 1);

      signal.notifyRecovered();
      expect(signal.generation, 2);
      expect(notified, 2);
    });

    test('没有订阅者时广播不会抛错', () {
      final signal = NetworkRecoverySignal();
      expect(signal.notifyRecovered, returnsNormally);
      expect(signal.generation, 1);
    });
  });
}
