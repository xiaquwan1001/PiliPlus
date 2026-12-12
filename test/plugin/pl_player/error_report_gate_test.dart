import 'package:piliplusplus/plugin/pl_player/utils/error_report_gate.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ErrorReportGate 时间窗去重', () {
    late DateTime now;
    late ErrorReportGate gate;

    setUp(() {
      now = DateTime(2026, 12, 10, 19, 0);
      gate = ErrorReportGate(clock: () => now);
    });

    test('首报放行，窗口内重复丢弃', () {
      expect(gate.shouldReport('a'), isTrue);
      now = now.add(const Duration(seconds: 3));
      expect(gate.shouldReport('a'), isFalse);
      now = now.add(const Duration(seconds: 6));
      expect(gate.shouldReport('a'), isFalse); // 9s，仍在 10s 窗内
    });

    test('超过窗口后重新放行', () {
      expect(gate.shouldReport('a'), isTrue);
      now = now.add(const Duration(seconds: 10));
      expect(gate.shouldReport('a'), isTrue);
    });

    test('不同 key 互不影响', () {
      expect(gate.shouldReport('a'), isTrue);
      expect(gate.shouldReport('b'), isTrue);
      expect(gate.shouldReport('a'), isFalse);
    });

    test('key 表不会无限增长', () {
      final g = ErrorReportGate(clock: () => now, maxKeys: 2);
      g.shouldReport('a');
      now = now.add(const Duration(seconds: 1));
      g.shouldReport('b');
      now = now.add(const Duration(seconds: 1));
      g.shouldReport('c');
      expect(g.trackedKeys, lessThanOrEqualTo(3));
      // 窗口外的旧 key 会被清掉
      now = now.add(const Duration(seconds: 30));
      g.shouldReport('d');
      expect(g.trackedKeys, lessThanOrEqualTo(2));
    });
  });

  group('ErrorReportGate 每媒体一次', () {
    test('同一 key 只放行一次，新媒体重置后再次放行', () {
      final now = DateTime(2026, 12, 10, 19, 0);
      final gate = ErrorReportGate(clock: () => now);
      expect(gate.oncePerMedia('hintCodec'), isTrue);
      expect(gate.oncePerMedia('hintCodec'), isFalse);
      gate.resetForNewMedia();
      expect(gate.oncePerMedia('hintCodec'), isTrue);
    });
  });
}
