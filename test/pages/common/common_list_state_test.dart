import 'dart:async';

import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/pages/common/common_list_controller.dart';
import 'package:flutter_test/flutter_test.dart';

/// 假分页控制器：每次请求挂起一个 Completer，由测试决定何时/如何响应，
/// 借此复现"在飞请求交错"的时序，全程无网络、无 UI。
class FakeListController extends CommonListController<String, String> {
  final List<Completer<LoadingState<String>>> requests = [];

  /// 每次 customGetData 被调用时看到的 page，用来断言请求真正发出。
  final List<int> requestedPages = [];

  final List<String?> toasts = [];

  /// 为 true 时让 customGetData 直接抛异常（模拟 html/风控页导致的解析崩溃）。
  bool throwOnNextRequest = false;

  @override
  Future<LoadingState<String>> customGetData() {
    requestedPages.add(page);
    if (throwOnNextRequest) {
      throwOnNextRequest = false;
      throw StateError('boom');
    }
    final completer = Completer<LoadingState<String>>();
    requests.add(completer);
    return completer.future;
  }

  @override
  List<String>? getDataList(String response) => [response];

  @override
  bool get endIfNullOrEmpty => false;

  @override
  void onRefreshErrorToast(String? errMsg) => toasts.add(errMsg);
}

void main() {
  group('CommonListController 失败路径', () {
    test('customGetData 抛异常 → Error 且 isLoading 复位，后续刷新可用', () async {
      final controller = FakeListController();

      controller.throwOnNextRequest = true;
      await controller.queryData();

      expect(controller.loadingState.value, isA<Error>());
      expect(controller.isLoading, isFalse);
      expect(controller.toasts, isEmpty);

      // 异常之后仍能再次刷新（未被 isLoading 卡死）
      final retry = controller.queryData();
      expect(
        controller.requestedPages,
        [1, 1],
        reason: '重试必须真的发出请求（第二次调用 customGetData）',
      );
      controller.requests.single.complete(const Success('ok'));
      await retry;

      expect(controller.loadingState.value.data, ['ok']);
      expect(controller.isLoading, isFalse);
    });

    test('loadMore 在飞时 refresh → 旧响应丢弃、page 复位为 1、列表不重复', () async {
      final controller = FakeListController();

      final first = controller.queryData();
      expect(controller.requestedPages, [1]);
      controller.requests[0].complete(const Success('p1'));
      await first;
      expect(controller.loadingState.value.data, ['p1']);
      expect(controller.page, 2, reason: '成功后 page 指向下一页');

      final more = controller.onLoadMore();
      expect(controller.requestedPages, [1, 2]);

      // refresh 不被在飞的 loadMore 丢弃；page/isEnd 在请求真正发出时复位
      final refresh = controller.onRefresh();
      expect(controller.requestedPages, [1, 2, 1], reason: 'refresh 必须真的发出');
      expect(controller.page, 1);

      // 旧的 loadMore 响应晚到 → 按代际丢弃，不得 page++ 也不得追加
      controller.requests[1].complete(const Success('p2'));
      await more;
      expect(controller.loadingState.value.data, ['p1'], reason: '旧响应不得改写列表');
      expect(controller.page, 1, reason: '旧响应不得推进 page');

      controller.requests[2].complete(const Success('r1'));
      await refresh;
      expect(controller.loadingState.value.data, ['r1']);
      expect(controller.page, 2);
      expect(controller.isLoading, isFalse);
    });

    test('有旧数据时刷新失败 → 保留 Success 并提示一次', () async {
      final controller = FakeListController();

      final first = controller.queryData();
      controller.requests[0].complete(const Success('p1'));
      await first;

      final refresh = controller.onRefresh();
      controller.requests[1].complete(const Error('网络错误'));
      await refresh;

      expect(controller.loadingState.value, isA<Success<List<String>?>>());
      expect(controller.loadingState.value.data, ['p1']);
      expect(controller.toasts, ['网络错误']);
      expect(controller.isLoading, isFalse);
    });

    test('首刷失败（无旧数据）→ 置 Error', () async {
      final controller = FakeListController();

      final first = controller.queryData();
      controller.requests[0].complete(const Error('boom'));
      await first;

      expect(controller.loadingState.value, isA<Error>());
      expect(controller.toasts, isEmpty);
      expect(controller.isLoading, isFalse);
    });

    test('isLoading 卡 true 时 onReload 仍恢复', () async {
      final controller = FakeListController();
      controller.isLoading = true; // 模拟异常导致的卡死

      final reload = controller.onReload();
      expect(controller.requestedPages, [1], reason: 'onReload 必须绕过守卫');

      controller.requests.single.complete(const Success('ok'));
      await reload;

      expect(controller.loadingState.value.data, ['ok']);
      expect(controller.isLoading, isFalse);
    });

    test('forceRetry 丢弃在飞响应，只接受最新一次', () async {
      final controller = FakeListController();

      final inFlight = controller.queryData();
      final retry = controller.forceRetry();
      expect(controller.requestedPages, [1, 1]);

      controller.requests[0].complete(const Success('stale'));
      await inFlight;
      expect(controller.loadingState.value, isA<Loading>(), reason: '旧响应必须丢弃');

      controller.requests[1].complete(const Success('fresh'));
      await retry;
      expect(controller.loadingState.value.data, ['fresh']);
      expect(controller.isLoading, isFalse);
    });
  });
}
