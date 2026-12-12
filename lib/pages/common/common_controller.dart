import 'dart:async';

import 'package:piliplusplus/common/widgets/flutter/refresh_indicator.dart';
import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/utils/extension/scroll_controller_ext.dart';
import 'package:easy_debounce/easy_throttle.dart';
import 'package:flutter/foundation.dart' show protected;
import 'package:flutter/widgets.dart' show ScrollController, GlobalKey;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';

mixin RefreshImplMixin on ScrollOrRefreshMixin {
  @override
  final GlobalKey<RefreshIndicatorState> refreshKey = .new();

  @override
  Future<void> showRefresh() => refreshKey.currentState?.show() ?? onRefresh();
}

mixin ScrollOrRefreshMixin {
  ScrollController get scrollController;

  GlobalKey<RefreshIndicatorState>? get refreshKey => null;

  void animateToTop() => scrollController.animToTop();

  Future<void> onRefresh();

  Future<void> showRefresh() => onRefresh();

  void toTopOrRefresh() {
    if (scrollController.hasClients) {
      if (scrollController.position.pixels == 0) {
        EasyThrottle.throttle(
          'topOrRefresh',
          const Duration(milliseconds: 500),
          showRefresh,
        );
      } else {
        animateToTop();
      }
    }
  }
}

abstract class CommonController<R, T> extends GetxController
    with ScrollOrRefreshMixin {
  @override
  final ScrollController scrollController = ScrollController();

  bool isLoading = false;

  /// 请求代际：每次 refresh/重试自增。响应回来时若代际已过期必须整段丢弃，
  /// 否则在飞的 loadMore 会把刷新后的 `page` 推错、列表出现重复页。
  int _reqGen = 0;

  @protected
  int get reqGen => _reqGen;

  @protected
  int beginReqGen() => ++_reqGen;

  /// 刷新失败时保留已加载的数据（只弹一次提示），仅“无旧数据”才整页 Error。
  bool get keepDataOnRefreshError => true;

  Rx<LoadingState> get loadingState;

  Future<LoadingState<R>> customGetData();

  Future<void> queryData([bool isRefresh = true]);

  bool customHandleResponse(bool isRefresh, Success<R> response) {
    return false;
  }

  bool handleError(String? errMsg) {
    return false;
  }

  /// 刷新失败但保留了旧数据时的用户提示（测试可覆盖以避免依赖 UI）。
  @protected
  void onRefreshErrorToast(String? errMsg, {bool keptData = true}) {
    SmartDialog.showToast(keptData ? '刷新失败，已保留上次内容' : '刷新失败');
  }

  /// 请求失败：refresh 有旧数据则保留 + 提示，无旧数据才置 Error；
  /// loadMore 失败不改状态（保持原语义，交由下次加载继续）。
  /// 子类重写 `handleError` 并返回 true 时（rcmd 保留上次推荐、member 降级为
  /// 空 Success）状态由子类决定，基类不再覆盖——与基线语义一致。
  @protected
  void handleQueryError(bool isRefresh, String? errMsg) {
    if (!isRefresh) return;
    if (handleError(errMsg)) {
      onRefreshErrorToast(errMsg, keptData: false);
      return;
    }
    if (loadingState.value is! Success || !keepDataOnRefreshError) {
      loadingState.value = Error(errMsg);
      return;
    }
    onRefreshErrorToast(errMsg);
  }

  @override
  Future<void> onRefresh() {
    return queryData();
  }

  Future<void> onLoadMore() {
    return queryData(false);
  }

  /// 错误页/重试按钮入口：绕过 `isLoading` 守卫，丢弃在飞请求后重发。
  Future<void> forceRetry() {
    isLoading = false;
    beginReqGen();
    return queryData();
  }

  Future<void> onReload() {
    return forceRetry();
  }

  @override
  void onClose() {
    scrollController.dispose();
    super.onClose();
  }
}
