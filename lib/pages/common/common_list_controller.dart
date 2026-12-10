import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/pages/common/common_controller.dart';
import 'package:get/get.dart';

abstract class CommonListController<R, T> extends CommonController<R, T> {
  int page = 1;
  bool isEnd = false;
  bool get endIfNullOrEmpty => true;
  bool get hasFooter => false;

  @override
  Rx<LoadingState<List<T>?>> loadingState =
      LoadingState<List<T>?>.loading().obs;

  void handleListResponse(List<T> dataList) {}

  List<T>? getDataList(R response) {
    return response as List<T>?;
  }

  void checkIsEnd(int length) {}

  @override
  Future<void> queryData([bool isRefresh = true]) async {
    // refresh 不被在飞的请求挡住（旧响应按代际丢弃）；loadMore 仍受单一 in-flight 保护。
    // 注意：page/isEnd 的复位不在这里做，由 onRefresh() 负责——子类用 page 当页哨兵
    // （rcmd/member_video 的 page=0、video/member 的 page==1），基类不得改写页号。
    if (!isRefresh && (isLoading || isEnd)) return;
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
      if (res case Success(:final response)) {
        if (!customHandleResponse(isRefresh, res)) {
          final dataList = getDataList(response);
          if (dataList == null || dataList.isEmpty) {
            if (endIfNullOrEmpty) isEnd = true;
            if (isRefresh) {
              loadingState.value = Success(dataList);
            } else if (hasFooter) {
              loadingState.refresh();
            }
            return;
          }
          handleListResponse(dataList);
          if (isRefresh) {
            checkIsEnd(dataList.length);
            loadingState.value = Success(dataList);
          } else if (loadingState.value case Success(:final response)) {
            response!.addAll(dataList);
            checkIsEnd(response.length);
            loadingState.refresh();
          }
        }
        page++;
      } else {
        handleQueryError(isRefresh, res is Error ? res.errMsg : null);
      }
    } finally {
      // 只有最新代际才允许复位；旧代际的 finally 不得清掉新请求的 in-flight 标记。
      if (gen == reqGen) isLoading = false;
    }
  }

  @override
  Future<void> onRefresh() {
    page = 1;
    isEnd = false;
    return super.onRefresh();
  }

  @override
  Future<void> onReload() {
    loadingState.value = LoadingState<List<T>?>.loading();
    return super.onReload();
  }
}
