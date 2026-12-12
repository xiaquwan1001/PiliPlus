import 'dart:async';

import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/models/common/search/search_type.dart';
import 'package:piliplusplus/models/search/result.dart';
import 'package:piliplusplus/pages/search_panel/controller.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeSearchData extends SearchNumData<String> {
  _FakeSearchData({super.list});
}

/// 探针控制器：请求由 Completer 控制，全程无网络、无 UI。
class _ProbeController extends SearchPanelController<_FakeSearchData, String> {
  _ProbeController()
    : super(keyword: 'keyword', searchType: SearchType.video, tag: 'probe');

  final List<int> requestedPages = [];
  final List<Completer<LoadingState<_FakeSearchData>>> requests = [];

  @override
  Future<LoadingState<_FakeSearchData>> customGetData() {
    requestedPages.add(page);
    final completer = Completer<LoadingState<_FakeSearchData>>();
    requests.add(completer);
    return completer.future;
  }
}

/// P2-9 回归：gaia 风控复查的重放是“必须执行”的请求，
/// 不得撞上在飞请求的 `isLoading` / 末页 `isEnd` 守卫被静默吞掉。
///
/// 阴性对照：
/// - 把 `replayQuery` 改回直接 `queryData(page == 1)`（不复位 `isLoading`、
///   不自增代际），在飞场景下第二次请求根本不会发出 → 断言变红；
/// - 去掉 `isEnd = false` → “末页重放”一例变红。
void main() {
  group('SearchPanelController gaia 重放', () {
    test('首屏请求在飞时重放 → 必须真的再发一次（按刷新语义替换列表）', () async {
      final controller = _ProbeController();

      final inFlight = controller.queryData();
      expect(controller.requestedPages, [1]);
      expect(controller.isLoading, isTrue);

      final replay = controller.replayQuery();
      expect(
        controller.requestedPages,
        [1, 1],
        reason: '重放不得被 isLoading 守卫丢弃',
      );

      // 旧响应晚到 → 按代际丢弃
      controller.requests[0].complete(Success(_FakeSearchData(list: ['stale'])));
      await inFlight;
      expect(controller.loadingState.value.dataOrNull, isNull);

      controller.requests[1].complete(
        Success(_FakeSearchData(list: ['fresh'])),
      );
      await replay;
      expect(controller.loadingState.value.data, ['fresh']);
      expect(controller.isLoading, isFalse);
    });

    test('翻页（page>1）重放 → 按 loadMore 语义重发同一页', () async {
      // 模拟上一页请求在飞
      final controller = _ProbeController()
        ..page = 2
        ..isLoading = true;

      final replay = controller.replayQuery();
      expect(
        controller.requestedPages,
        [2],
        reason: '翻页重放必须真的发出且沿用当前 page',
      );
      expect(controller.isLoading, isTrue);

      controller.requests.single.complete(
        Success(_FakeSearchData(list: ['p2'])),
      );
      await replay;
      expect(controller.isLoading, isFalse);
    });

    test('已到末页（isEnd）时重放 → 仍必须真的发出', () async {
      // 末页守卫 `!isRefresh && (isLoading || isEnd)` 同样会吞掉重放；
      // 阴性对照：`replayQuery` 里去掉 `isEnd = false`，本断言直接变红。
      final controller = _ProbeController()
        ..page = 2
        ..isEnd = true
        ..isLoading = true;
      controller.loadingState.value = Success(<String>['p1']);

      final replay = controller.replayQuery();
      expect(
        controller.requestedPages,
        [2],
        reason: 'isEnd 时重放同样不得被守卫吞掉',
      );
      expect(controller.isEnd, isFalse);

      controller.requests.single.complete(
        Success(_FakeSearchData(list: ['p2'])),
      );
      await replay;
      expect(controller.loadingState.value.data, ['p1', 'p2']);
      expect(controller.isLoading, isFalse);
    });
  });
}
