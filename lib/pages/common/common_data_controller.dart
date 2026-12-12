import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/pages/common/common_controller.dart';
import 'package:get/get.dart';

abstract class CommonDataController<R, T> extends CommonController<R, T> {
  @override
  Rx<LoadingState<T>> loadingState = LoadingState<T>.loading().obs;

  @override
  Future<void> queryData([bool isRefresh = true]) async {
    // 分页预取（loadMore）必须有在途守卫：视图侧在 build/滚动里触发时，同一
    // cursor 会被重复发出，两份响应都把同一页 insertAll 进列表（F2-03）。
    // refresh 仍不被挡（新请求获胜，旧响应按代际丢弃）。
    // 注意：守卫只挡「发起」，`isLoading` 一律由下方 finally 复位。
    if (!isRefresh && isLoading) return;
    final gen = beginReqGen();
    isLoading = true;
    try {
      final LoadingState<R> res;
      try {
        res = await customGetData();
      } catch (e) {
        if (gen == reqGen) handleQueryError(isRefresh, e.toString());
        return;
      }
      if (gen != reqGen) return;
      if (res is Success<R>) {
        if (!customHandleResponse(isRefresh, res)) {
          loadingState.value = res as LoadingState<T>;
        }
      } else {
        handleQueryError(isRefresh, res is Error ? res.errMsg : null);
      }
    } finally {
      if (gen == reqGen) isLoading = false;
    }
  }

  @override
  Future<void> onReload() {
    loadingState.value = LoadingState<T>.loading();
    return super.onReload();
  }
}
