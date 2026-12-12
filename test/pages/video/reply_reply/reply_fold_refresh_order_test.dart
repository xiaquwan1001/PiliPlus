import 'dart:async';

import 'package:piliplusplus/grpc/bilibili/main/community/reply/v1.pb.dart'
    show FoldCard, ReplyInfo;
import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/pages/video/reply_reply/controller.dart';
import 'package:flutter_test/flutter_test.dart';

/// 探针控制器：普通翻页请求挂 Completer，取折页走可注入的假 fetch，
/// 两者都是同步可观测的事件序列，全程无网络、无 UI。
class _ProbeReplyController extends VideoReplyReplyController {
  _ProbeReplyController()
    : super(
        hasRoot: false,
        id: null,
        oid: 1001,
        rpid: 2002,
        dialog: null,
        replyType: 1,
      );

  /// 实际发生的事件顺序（折页落地 / 刷新请求发出 / 刷新结果应用）。
  final log = <String>[];

  final refreshRequests = <Completer<LoadingState>>[];
  int refreshCalls = 0;
  int foldFetches = 0;
  Completer<void>? _foldGate;

  /// 替身 `BaseReplyFoldMixin.loadFoldList`：响应时机由测试控制，
  /// 落库动作与真实实现一致（追加条目 + `count` 累加）。
  @override
  Future<void> loadFoldList({bool toast = true}) async {
    foldFetches++;
    _foldGate = Completer<void>();
    await _foldGate!.future;
    foldCard = null;
    count.value += 1;
    loadingState
      ..value.data!.add(ReplyInfo())
      ..refresh();
    log.add('fold-appended');
  }

  void completeFold() => _foldGate!.complete();

  @override
  Future<LoadingState> customGetData() {
    refreshCalls++;
    log.add('refresh-requested');
    final completer = Completer<LoadingState>();
    refreshRequests.add(completer);
    return completer.future;
  }

  /// 真实控制器要解析 grpc 响应，这里只模拟“整表替换”。
  @override
  bool customHandleResponse(bool isRefresh, Success response) {
    log.add('refresh-applied');
    loadingState.value = Success(response.response as List<ReplyInfo>);
    return true;
  }
}

/// P1-1 回归：`onRefresh` 取消自动重排后仍必须等在飞的“取折页”落地。
///
/// `loadFoldList` 走 grpc、没有基类的代际判断，若刷新不等它：
/// 刷新把列表替换成第 1 页后，旧折页响应才 `addAll` 进来并污染 `count`。
///
/// 阴性对照：删掉 `onRefresh` 里的 `if (_inflightReply case final f?) await f;`
/// （旧实现），"折页仍在飞时不得开始刷新"断言立即变红。
void main() {
  test('在飞折页 + 下拉刷新：刷新必须等折页落地，旧折页不得追加进刷新后的列表', () async {
    final controller = _ProbeReplyController();
    controller.loadingState.value = Success(<ReplyInfo>[ReplyInfo()]);
    controller.count.value = 5;
    // 已到末页且还有折页 ⇒ 自动翻页这一轮走“取折页”
    controller.isEnd = true;
    controller.foldCard = FoldCard();

    controller.nextReplyRound();
    expect(controller.foldFetches, 1, reason: '已到末页且还有折页时应进入取折页');

    final refresh = controller.onRefresh();
    await pumpEventQueue();
    expect(
      controller.refreshCalls,
      0,
      reason: '折页仍在飞时不得开始刷新，否则旧折页会被追加进刷新后的新列表',
    );

    controller.completeFold();
    await pumpEventQueue();
    expect(controller.refreshCalls, 1, reason: '折页落地后才允许发出刷新请求');
    expect(controller.log, ['fold-appended', 'refresh-requested']);

    controller.refreshRequests.single.complete(Success(<ReplyInfo>[ReplyInfo()]));
    await refresh;

    expect(controller.log, [
      'fold-appended',
      'refresh-requested',
      'refresh-applied',
    ]);
    expect(
      controller.loadingState.value.data,
      hasLength(1),
      reason: '刷新后的列表只含新一页，旧折页不得被追加',
    );
    expect(controller.foldFetches, 1, reason: '刷新已自增代际，在飞折页回来后不得再排一轮');
  });
}
