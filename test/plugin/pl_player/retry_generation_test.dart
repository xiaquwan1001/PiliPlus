import 'dart:io';

import 'package:piliplusplus/plugin/pl_player/controller.dart';
import 'package:flutter_test/flutter_test.dart';

/// F1-05：`_openDataSource` 的非 refetch 路径只复位恢复预算/看门狗，
/// **不取消**上一个媒体排的 `_retryTimer` ⇒ 换片/换清晰度后旧定时器醒来，
/// 会对新数据源再打一发 `refetchAndPlay` / `refreshPlayer`（双开/重开错源）。
///
/// F1-06：`refetchAndPlay` 的 `_refetching` 只在 refetch 分支置位，
/// `reopenCurrent`（直播占位「重试」）分支在 `await` 期间不设防 ⇒ 连点可
/// 并发两次 `open`。
///
/// `PlPlayerController` 需要 libmpv，这里用两段证据：
/// - [`shouldRetryNow`] 纯函数（退避定时器醒来时按媒体代际丢弃过期动作）；
/// - 源码契约：取消 + 换代写在 `_openDataSource`，两条恢复分支都在
///   `_refetching` 保护内。阴性对照见 REPORT-L-plplayer.md。
void main() {
  final source = File(
    'lib/plugin/pl_player/controller.dart',
  ).readAsStringSync();

  String slice(String from, {required String to}) {
    final start = source.indexOf(from);
    expect(start, isNonNegative, reason: 'controller.dart 里找不到 `$from`');
    final end = source.indexOf(to, start + from.length);
    expect(end, greaterThan(start), reason: '`$from` 之后找不到 `$to`');
    return source.substring(start, end);
  }

  group('shouldRetryNow（媒体代际）', () {
    test('同一代际：执行', () {
      expect(shouldRetryNow(0, 0), isTrue);
      expect(shouldRetryNow(7, 7), isTrue);
    });

    test('换过媒体（代际推进）：丢弃这次重试', () {
      expect(shouldRetryNow(3, 4), isFalse);
      expect(shouldRetryNow(0, 1), isFalse);
    });
  });

  group('F1-05: 换媒体后旧退避定时器作废', () {
    String nonRefetchResetBlock() {
      // _openDataSource 里「复位恢复预算」的那段：从 _stopWatchdog() 到
      // lastPlayerError.value = null;
      return slice(
        '      // 初始化数据加载状态\n      dataStatus.value = DataStatus.loading;\n      _stopWatchdog();',
        to: 'lastPlayerError.value = null;',
      );
    }

    test('非 refetch 复位块取消旧 _retryTimer', () {
      final block = nonRefetchResetBlock();
      expect(
        block,
        contains('_retryTimer?.cancel();'),
        reason: '换片/换清晰度必须取消上一个媒体排的退避重试（F1-05）',
      );
      expect(block, contains('_retryTimer = null;'));
    });

    test('每次 open 新数据源都推进 _mediaGeneration', () {
      final block = nonRefetchResetBlock();
      expect(block, contains('_mediaGeneration += 1;'));
    });

    test('换代在非 refetch 复位块之外：refetch 也换代', () {
      final open = slice(
        'Future<void> _openDataSource(',
        to: 'await _createVideoController(',
      );
      final blockAt = open.indexOf(
        'if (!_refetching) {\n        _recovery.resetForNewMedia();',
      );
      expect(
        blockAt,
        isNonNegative,
        reason: '找不到非 refetch 复位块（`if (!_refetching) {` + resetForNewMedia）',
      );

      // 用花括号配平找这个块的闭合 `}`：换代必须在块外，否则 refetch 不换代。
      var depth = 0;
      var closeAt = -1;
      for (var i = open.indexOf('{', blockAt); i < open.length; i++) {
        if (open[i] == '{') depth += 1;
        if (open[i] == '}') {
          depth -= 1;
          if (depth == 0) {
            closeAt = i;
            break;
          }
        }
      }
      expect(closeAt, greaterThan(blockAt), reason: '非 refetch 复位块没有闭合 }');

      final genAt = open.indexOf('_mediaGeneration += 1;');
      expect(
        genAt,
        isNonNegative,
        reason: '_openDataSource 没有推进 _mediaGeneration',
      );
      expect(
        genAt,
        greaterThan(closeAt),
        reason: '换代必须写在 `if (!_refetching) { ... }` 块外（refetch 也是新 open）',
      );
    });

    test('refreshPlayer 每次重开都换代，且位于 ctr.open 之前', () {
      final refresh = slice(
        'Future<void>? refreshPlayer()',
        to: 'bool _refetching = false;',
      );
      final genAt = refresh.indexOf('_mediaGeneration += 1;');
      final openAt = refresh.indexOf('return ctr.open(media, play: true);');
      expect(
        openAt,
        isNonNegative,
        reason: 'refreshPlayer 里找不到 `return ctr.open(media, play: true);`',
      );
      expect(
        genAt,
        isNonNegative,
        reason: 'refreshPlayer 重开也是新的一次 open，必须推进 _mediaGeneration',
      );
      expect(
        genAt,
        lessThan(openAt),
        reason: '代际必须在真正 open 之前推进，否则旧退避定时器还能补一发',
      );
    });

    test('退避定时器醒来时按代际复核，过期动作不执行', () {
      final retry = slice(
        'void _scheduleRetry(Duration delay, VoidCallback action)',
        to: '/// 加载观测',
      );
      expect(retry, contains('final scheduledGeneration = _mediaGeneration;'));
      expect(
        retry,
        contains('shouldRetryNow(scheduledGeneration, _mediaGeneration)'),
      );
      // 复核必须挡在 action() 之前。
      expect(
        retry.indexOf('shouldRetryNow('),
        lessThan(retry.indexOf('action();')),
      );
    });
  });

  group('F1-06: 两条恢复分支同一把 _refetching 闸门', () {
    String refetchBody() {
      return slice(
        'Future<void> refetchAndPlay({bool manual = false}) async {',
        to: 'void _clearRecoveryError()',
      );
    }

    test('_refetching 早于 reopenCurrent 分支置位', () {
      final body = refetchBody();
      final gateAt = body.indexOf('_refetching = true;');
      final branchAt = body.indexOf('RecoveryPath.reopenCurrent');
      expect(gateAt, isNonNegative);
      expect(branchAt, isNonNegative);
      expect(
        gateAt,
        lessThan(branchAt),
        reason: 'reopenCurrent 分支也要在 _refetching 保护内（F1-06）',
      );
    });

    test('reopen 与 refetch 都在 try/finally 保护内，finally 才复位', () {
      final body = refetchBody();
      final gateAt = body.indexOf('_refetching = true;');
      final finallyAt = body.indexOf('finally {');
      expect(finallyAt, greaterThan(gateAt));

      final guarded = body.substring(gateAt, finallyAt);
      expect(guarded, contains('await reopen;'));
      expect(guarded, contains('await _applyDataSource(source'));
      expect(
        guarded,
        isNot(contains('_refetching = false')),
        reason: '_refetching 只允许在 finally 复位',
      );
    });

    test('并发早退仍看 _refetching', () {
      expect(
        refetchBody(),
        contains('if (dataSource is FileSource || _refetching) return;'),
      );
    });
  });
}
