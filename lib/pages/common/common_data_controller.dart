import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/pages/common/common_controller.dart';
import 'package:get/get.dart';

abstract class CommonDataController<R, T> extends CommonController<R, T> {
  @override
  Rx<LoadingState<T>> loadingState = LoadingState<T>.loading().obs;

  @override
  Future<void> queryData([bool isRefresh = true]) async {
    if (isLoading) return;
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
