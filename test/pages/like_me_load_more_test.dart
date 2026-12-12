import 'dart:async';
import 'dart:io';

import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/models_new/msg/msg_like/cursor.dart';
import 'package:piliplusplus/models_new/msg/msg_like/data.dart';
import 'package:piliplusplus/models_new/msg/msg_like/item.dart';
import 'package:piliplusplus/models_new/msg/msg_like/latest.dart';
import 'package:piliplusplus/models_new/msg/msg_like/total.dart';
import 'package:piliplusplus/pages/msg_feed_top/like_me/controller.dart';
import 'package:flutter_test/flutter_test.dart';

/// F2-03：「收到的赞」的 loadMore 曾在 `itemBuilder` 里触发，而
/// [CommonDataController.queryData] 没有在途守卫 ⇒ 任意一次重建都会再发一条
/// 同 cursor 的请求，两份响应都把同一页 `insertAll` 进列表（成对重复条目）。
///
/// 这里钉住修法的两半：
/// 1. 控制器侧：在途的 loadMore 会挡住第二次 loadMore（请求计数 == 1）；
/// 2. 响应侧：cursor 未推进的重复页必须丢弃，不得再次 insertAll。
///
/// 视图侧（触发点移出 build）用源码断言钉住，理由：真实页面依赖
/// `Get.put` + 网络 + 滚动物理，假页面覆盖不到 `view.dart` 的 build 语义。
///
/// 阴性对照见 LANE-FE.md：删掉 `queryData` 的 `if (!isRefresh && isLoading) return;`，
/// 或删掉 `customHandleResponse` 的 cursor 去重，第一条用例就会红；把
/// `onLoadMore` 放回 `itemBuilder`，第三条用例红。
class _FakeLikeMeController extends LikeMeController {
  final List<Completer<LoadingState<MsgLikeData>>> requests = [];

  @override
  Future<LoadingState<MsgLikeData>> customGetData() {
    final completer = Completer<LoadingState<MsgLikeData>>();
    requests.add(completer);
    return completer.future;
  }
}

MsgLikeData _page({
  required int cursorId,
  required int cursorTime,
  required List<int> itemIds,
  bool isEnd = false,
}) {
  return MsgLikeData(
    latest: Latest(items: <MsgLikeItem>[]),
    total: Total(
      cursor: Cursor(isEnd: isEnd, id: cursorId, time: cursorTime),
      items: [for (final id in itemIds) MsgLikeItem(id: id)],
    ),
  );
}

void main() {
  group('like_me loadMore 在途守卫（请求计数）', () {
    test('第一次 loadMore 被挂住时，第二次不得再发请求', () async {
      final controller = _FakeLikeMeController();

      final refresh = controller.queryData();
      controller.requests[0].complete(
        Success(_page(cursorId: 100, cursorTime: 1, itemIds: [1])),
      );
      await refresh;
      expect(controller.cursor, 100);

      final first = controller.onLoadMore();
      expect(controller.requests.length, 2);
      expect(controller.isLoading, isTrue);

      // 视图侧重建/重复滚动会在第一次仍在飞时再触发一次；不 await：正常实现里
      // 守卫命中后立即返回，挂了就是重复请求。
      controller.onLoadMore();
      expect(
        controller.requests.length,
        2,
        reason: '在途时第二次 loadMore 不得再产生请求（同 cursor 重复请求）',
      );

      controller.requests[1].complete(
        Success(_page(cursorId: 200, cursorTime: 2, itemIds: [2])),
      );
      await first;

      expect(controller.isLoading, isFalse, reason: 'finally 必须复位 isLoading');
      expect(controller.cursor, 200);

      // 守卫只挡在途，不挡正常分页。
      final third = controller.onLoadMore();
      expect(controller.requests.length, 3);
      controller.requests[2].complete(
        Success(_page(cursorId: 300, cursorTime: 3, itemIds: [3], isEnd: true)),
      );
      await third;
      expect(controller.cursor, 300);
    });
  });

  group('like_me 响应按 cursor 去重', () {
    test('cursor 未推进的重复页被丢弃，列表不出现成对重复条目', () async {
      final controller = _FakeLikeMeController();

      final refresh = controller.queryData();
      controller.requests[0].complete(
        Success(_page(cursorId: 100, cursorTime: 1, itemIds: [1, 2])),
      );
      await refresh;

      final first = controller.onLoadMore();
      controller.requests[1].complete(
        Success(_page(cursorId: 200, cursorTime: 2, itemIds: [3])),
      );
      await first;

      var pair = controller.loadingState.value.data;
      expect(pair.second.map((e) => e.id), [1, 2, 3]);
      final beforeSecondPage = pair;

      // 绕过在途守卫模拟「两条同 cursor 请求都已经在飞」：先让守卫复位，
      // 再喂一份与上次完全相同的页。真实场景里这就是重复请求的第二份响应。
      final duplicate = controller.customHandleResponse(
        false,
        Success(_page(cursorId: 200, cursorTime: 2, itemIds: [3])),
      );
      expect(duplicate, isTrue, reason: '重复页视为已处理');
      pair = controller.loadingState.value.data;
      expect(
        identical(pair, beforeSecondPage),
        isTrue,
        reason: 'cursor 未推进的响应必须整段丢弃，不得改写列表',
      );
      expect(pair.second.map((e) => e.id), [1, 2, 3]);
      expect(controller.cursor, 200);
    });
  });

  group('like_me 视图触发点', () {
    test('itemBuilder 里不再触发 onLoadMore，触发改由滚动/首帧补拉', () {
      final source = File(
        'lib/pages/msg_feed_top/like_me/view.dart',
      ).readAsStringSync();

      expect(
        source.contains('index == total.length - 1'),
        isFalse,
        reason: 'build 阶段按 index 触发 loadMore 就是 F2-03 的根因',
      );
      expect(source.contains('total.isEmpty && index == latest.length - 1'), isFalse);
      expect(source.contains('_scrollController.addListener'), isTrue);
      expect(source.contains('controller: _scrollController'), isTrue);
      expect(source.contains('addPostFrameCallback'), isTrue);
    });
  });
}
