import 'package:piliplusplus/plugin/pl_player/utils/player_error_policy.dart';
import 'package:flutter_test/flutter_test.dart';

/// 直播错误分支（AUDIT §2.1 P0-3）：以前直播只认 3 个前缀、3s 后
/// `refreshPlayer()`（同 URL、无上限、Timer 不可取消），其余（含 403）
/// 直接 return ⇒ 永久「加载中」。现在直播与点播共用
/// [PlayerErrorPolicy.classifyPlayerError] + [PlayerErrorPolicy.decideRetry]
/// + [RecoveryBudget]，因此这里用「控制器实际会走的决策序列」做回归：
///   - 每个直播错误文本都必须归类成会动作的两类之一（不能落进 other 干等）；
///   - 退避按 3s/6s/12s 递增；
///   - 用尽 [PlayerErrorPolicy.maxRetries] 后必须停（旧行为是无限重开）。
void main() {
  /// 直接驱动控制器实际使用的决策函数 [PlayerErrorPolicy.decideAction]：
  /// 原先这里用 `decideRetry` 把决策循环重写了一遍，控制器改坏也不会红。
  /// 返回每次重试的延迟；预算用尽（或本来就无动作）返回 null。
  List<Duration?> runRetries(
    String event, {
    bool isLive = false,
    int limit = 10,
  }) {
    final kind = PlayerErrorPolicy.classifyPlayerError(event);
    final budget = RecoveryBudget();
    final delays = <Duration?>[];
    for (var i = 0; i < limit; i++) {
      final action = PlayerErrorPolicy.decideAction(
        isLive: isLive,
        kind: kind,
        budget: budget,
      );
      if (action.delay == null) {
        delays.add(null);
        break;
      }
      delays.add(action.delay);
      switch (kind) {
        case PlayerErrorKind.urlInvalid:
          budget.urlInvalid += 1;
        case PlayerErrorKind.transient:
          budget.transient += 1;
        case PlayerErrorKind.codec:
        case PlayerErrorKind.other:
          break;
      }
    }
    return delays;
  }

  group('直播 stream.error 走统一预算', () {
    test('直播侧三种历史前缀都还在会动作的两类里', () {
      const liveEvents = [
        'tcp: ffurl_read returned 0',
        'Failed to open https://pull.example.com/live.m3u8.',
        'Can not open external file https://pull.example.com/live.m3u8.',
      ];
      for (final event in liveEvents) {
        final kind = PlayerErrorPolicy.classifyPlayerError(event);
        expect(
          kind,
          anyOf(PlayerErrorKind.urlInvalid, PlayerErrorKind.transient),
          reason: '$event 必须触发恢复动作，而不是静默 return',
        );
      }
    });

    test('中途 403（旧代码永久加载中的那类）现在会 refetch', () {
      expect(
        PlayerErrorPolicy.classifyPlayerError(
          'https: HTTP error 403 Forbidden',
        ),
        PlayerErrorKind.urlInvalid,
      );
    });

    test('退避递增且封顶：3s / 6s / 12s 后停止', () {
      expect(runRetries('tcp: ffurl_read returned 0'), [
        const Duration(seconds: 3),
        const Duration(seconds: 6),
        const Duration(seconds: 12),
        null,
      ]);
      expect(
        runRetries('https: HTTP error 403 Forbidden'),
        const [
          Duration(seconds: 3),
          Duration(seconds: 6),
          Duration(seconds: 12),
          null,
        ],
      );
    });

    test('非恢复类错误不排重试（不制造无休止重连）', () {
      expect(
        runRetries('error running command: something odd'),
        [null],
        reason: 'other 类只上报，不应重试',
      );
    });
  });

  group('RecoveryBudget 是直播/点播共用的上限', () {
    test('transient 计数到 maxRetries 后不再重试', () {
      final budget = RecoveryBudget();
      var retries = 0;
      for (var i = 0; i < 10; i++) {
        final decision = PlayerErrorPolicy.decideRetry(
          PlayerErrorKind.transient,
          budget.transient,
        );
        if (!decision.shouldRetry) break;
        budget.transient += 1;
        retries += 1;
      }
      expect(retries, PlayerErrorPolicy.maxRetries);
    });

    test('卡住不动时预算不会自行恢复（避免 refetch 循环）', () {
      final budget = RecoveryBudget()..autoRefetch = PlayerErrorPolicy.maxAutoRefetches;
      for (var i = 0; i < 100; i++) {
        budget.onStallTick();
      }
      expect(budget.autoRefetch, PlayerErrorPolicy.maxAutoRefetches);
    });
  });
}
