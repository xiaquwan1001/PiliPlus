import 'package:piliplusplus/plugin/pl_player/utils/player_error_policy.dart';
import 'package:flutter_test/flutter_test.dart';

/// `PlPlayerController._handlePlayerError` 的决策已下沉成
/// [PlayerErrorPolicy.decideAction]，控制器只做接线。因此这里断言的是控制器
/// **真正会执行的动作**，而不是在测试里重写一遍决策循环
/// （旧 `live_error_recovery_test.dart` 的 `runRetries` 就是重写，改坏控制器不红）。
///
/// 阴性对照（已实测）：把 `decideAction` 的直播语义改回旧实现
/// 「`if (isLive)` ⇒ 不论 kind/预算，固定 3s 后重开」，下面带「直播」的用例
/// 全部变红——旧实现既不看 kind（codec/403 混在一起），也没有预算上限。
void main() {
  PlayerErrorAction decide({
    required bool isLive,
    required String event,
    RecoveryBudget? budget,
  }) => PlayerErrorPolicy.decideAction(
    isLive: isLive,
    kind: PlayerErrorPolicy.classifyPlayerError(event),
    budget: budget ?? RecoveryBudget(),
  );

  const forbidden = 'https: HTTP error 403 Forbidden';
  const tcpRead = 'tcp: ffurl_read returned 0xdfb9b0bb';
  const codecFailure = 'Could not open codec';

  group('直播：分类 + 预算 + 退避（旧分支是固定 3s 无限重开）', () {
    test('直播 403 走 refetch，提示说「重连」而不是「重新获取播放地址」', () {
      final action = decide(isLive: true, event: forbidden);
      expect(action.kind, PlayerErrorActionKind.refetch);
      expect(action.delay, const Duration(seconds: 3));
      expect(action.toast, '直播连接中断，正在重连');
      // 旧分支对 403 直接 return（永久「加载中」），setErrorState 也只在
      // 预算耗尽时才为真。
      expect(action.setErrorState, isFalse);
    });

    test('直播 urlInvalid 按 3s/6s/12s 退避后落错误态（旧分支永远 3s）', () {
      final budget = RecoveryBudget();
      final delays = <Duration?>[];
      for (var i = 0; i < 5; i++) {
        final action = decide(isLive: true, event: forbidden, budget: budget);
        if (action.kind != PlayerErrorActionKind.refetch) {
          expect(action.kind, PlayerErrorActionKind.exhausted);
          expect(action.setErrorState, isTrue);
          delays.add(null);
          break;
        }
        delays.add(action.delay);
        budget.urlInvalid += 1;
      }
      expect(delays, const [
        Duration(seconds: 3),
        Duration(seconds: 6),
        Duration(seconds: 12),
        null,
      ]);
    });

    test('直播 codec 不重试（旧分支会把 codec 文本也 3s 后重开）', () {
      final action = decide(isLive: true, event: codecFailure);
      expect(action.kind, PlayerErrorActionKind.hintCodec);
      expect(action.delay, isNull);
      expect(action.toast, isNull);
    });

    test('直播 transient → 重开同一地址，不等缓冲条件、也不先轮换候选', () {
      final action = decide(isLive: true, event: tcpRead);
      expect(action.kind, PlayerErrorActionKind.reopen);
      expect(action.delay, const Duration(seconds: 3));
      expect(action.toast, '直播连接中断，正在重连');
      expect(
        action.requiresBufferStall,
        isFalse,
        reason: '直播没有 buffered 语义，卡住时必须直接重连',
      );
    });

    test('直播 transient 预算用尽 → 错误态（不再无限重连）', () {
      final budget = RecoveryBudget()..transient = PlayerErrorPolicy.maxRetries;
      final action = decide(isLive: true, event: tcpRead, budget: budget);
      expect(action.kind, PlayerErrorActionKind.exhausted);
      expect(action.errorText, '网络连接不稳定，重试次数已用完');
      expect(action.setErrorState, isTrue);
      expect(action.tryCandidateRotation, isFalse);
    });
  });

  group('点播：与直播共用预算，但动作/文案不同', () {
    test('点播 403 走 refetch，提示「重新获取」', () {
      final action = decide(isLive: false, event: forbidden);
      expect(action.kind, PlayerErrorActionKind.refetch);
      expect(action.toast, '播放地址已失效，正在重新获取');
      expect(action.delay, const Duration(seconds: 3));
    });

    test('点播 transient 只在缓冲中且无数据时才重开', () {
      final action = decide(isLive: false, event: tcpRead);
      expect(action.kind, PlayerErrorActionKind.reopen);
      expect(action.requiresBufferStall, isTrue);
      expect(action.toast, '视频链接打开失败，重试中');
    });

    test('点播 urlInvalid 预算用尽：先试 backup_url 候选，且不置 DataStatus.error', () {
      final budget = RecoveryBudget()
        ..urlInvalid = PlayerErrorPolicy.maxRetries;
      final action = decide(isLive: false, event: forbidden, budget: budget);
      expect(action.kind, PlayerErrorActionKind.exhausted);
      expect(action.tryCandidateRotation, isTrue);
      expect(
        action.setErrorState,
        isFalse,
        reason: '点播有错误占位 UI，不需要额外置 DataStatus.error',
      );
    });
  });

  group('decideAction 是只读纯函数', () {
    test('预算由调用方累加：同一 budget 连续调用得到同一动作', () {
      final budget = RecoveryBudget();
      final first = decide(isLive: true, event: forbidden, budget: budget);
      final second = decide(isLive: true, event: forbidden, budget: budget);
      expect(budget.urlInvalid, 0);
      expect(second.kind, first.kind);
      expect(second.delay, first.delay);

      budget.urlInvalid += 1;
      expect(
        decide(isLive: true, event: forbidden, budget: budget).delay,
        const Duration(seconds: 6),
      );
    });

    test('other 类只上报，不排重试、不置错误态', () {
      for (final event in ['error running command: x', 'something odd']) {
        final action = decide(isLive: true, event: event);
        expect(action.kind, PlayerErrorActionKind.report, reason: event);
        expect(action.delay, isNull);
      }
    });
  });

  group('recoveryPathFor（refetchAndPlay 的路径选择）', () {
    test('直播带自己注入的 refetch 回调 ⇒ 走页面重取（F1-01）', () {
      // 直播地址 `UrlInfo.extra` 是带签名的 query，会过期：重开同一地址永远
      // 救不回来。直播间在构造时就把回调换成「重新 queryLiveUrl」
      // （`live_room/controller.dart`），所以选路不再对 isLive 特判。
      // 阴性对照：改回 `isLive || !hasRefetchDataSource ? ...`，本条必红。
      expect(
        recoveryPathFor(isLive: true, hasRefetchDataSource: true),
        RecoveryPath.refetchFromPage,
      );
    });

    test('直播没有 refetch 回调时退化为重开当前地址', () {
      expect(
        recoveryPathFor(isLive: true, hasRefetchDataSource: false),
        RecoveryPath.reopenCurrent,
      );
    });

    test('点播有回调才走 refetch，没有就退化为重开当前地址', () {
      expect(
        recoveryPathFor(isLive: false, hasRefetchDataSource: true),
        RecoveryPath.refetchFromPage,
      );
      expect(
        recoveryPathFor(isLive: false, hasRefetchDataSource: false),
        RecoveryPath.reopenCurrent,
      );
    });
  });
}
