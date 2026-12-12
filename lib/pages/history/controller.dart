import 'package:piliplusplus/common/widgets/dialog/dialog.dart';
import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/http/user.dart';
import 'package:piliplusplus/models_new/history/data.dart';
import 'package:piliplusplus/models_new/history/list.dart';
import 'package:piliplusplus/models_new/history/tab.dart';
import 'package:piliplusplus/pages/common/multi_select/multi_select_controller.dart';
import 'package:piliplusplus/pages/history/base_controller.dart';
import 'package:piliplusplus/utils/accounts/account.dart';
import 'package:piliplusplus/utils/extension/scroll_controller_ext.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:piliplusplus/utils/storage_key.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// B4-09 翻页判据：非刷新页且 cursor 未前进（max/viewAt 均不变）⇒ 视为到底，
/// 不再发请求（防无限翻页）。cursor 缺失/空时不算（回退旧 max/viewAt 路径）。
bool historyCursorShouldStop({
  required bool isRefresh,
  required HistoryCursor cursor,
  HistoryCursor? prev,
}) {
  if (isRefresh || cursor.isEmpty) return false;
  return cursor.notAdvancedFrom(prev);
}

class HistoryController
    extends MultiSelectController<HistoryData, HistoryItemModel>
    with GetSingleTickerProviderStateMixin {
  HistoryController(this.type);

  late final baseCtr = Get.put(HistoryBaseController());

  Account get account => baseCtr.account;

  final String? type;
  TabController? tabController;
  late RxList<HistoryTab> tabs = <HistoryTab>[].obs;

  int? max;
  int? viewAt;
  HistoryCursor? cursor;
  HistoryCursor? lastCursor;

  @override
  RxInt get rxCount => baseCtr.checkedCount;

  @override
  RxBool get enableMultiSelect => baseCtr.enableMultiSelect;

  @override
  void onInit() {
    super.onInit();
    historyStatus();
    queryData();
  }

  @override
  Future<void> onRefresh() {
    max = null;
    viewAt = null;
    cursor = null;
    lastCursor = null;
    return super.onRefresh();
  }

  @override
  List<HistoryItemModel>? getDataList(HistoryData response) {
    return response.list;
  }

  @override
  bool customHandleResponse(bool isRefresh, Success<HistoryData> response) {
    final data = response.response;
    final last = data.list?.lastOrNull;
    if (last == null) {
      isEnd = true;
      max = viewAt = null;
    } else {
      isEnd = false;
      max = last.history.oid;
      viewAt = last.viewAt;
    }

    // cursor 优先：服务端返回了 cursor 就以它为翻页依据；
    // cursor 未前进（max/viewAt 均不变）视为到底，不再发请求。
    final cursor = data.cursor;
    if (cursor != null && !cursor.isEmpty) {
      if (historyCursorShouldStop(
        isRefresh: isRefresh,
        cursor: cursor,
        prev: lastCursor,
      )) {
        isEnd = true;
      }
      lastCursor = cursor;
      this.cursor = cursor;
      max = cursor.max ?? max;
      viewAt = cursor.viewAt ?? viewAt;
    }

    if (isRefresh && type == null) {
      final tab = data.tab;
      if (tabs.isEmpty && tab != null && tab.isNotEmpty) {
        tabs.value = tab;
        tabController = TabController(length: tab.length + 1, vsync: this);
      }
    }

    return false;
  }

  // 观看历史暂停状态
  Future<void> historyStatus() async {
    // 账号按「发起时」钉住：await 期间用户可能已经切号，现取会把 A 的响应
    // 写进 B 的键（AccountScopedKey.historyPause(mid)）。
    final acc = account;
    final res = await UserHttp.historyStatus(account: acc);
    if (res case Success(:final response)) {
      HistoryPauseStore.save(
        GStorage.localCache,
        mid: acc.mid,
        paused: response,
      );
      // 真切了号就不把旧账号的暂停态写进新账号的 UI 快照
      if (identical(account, acc)) {
        baseCtr.pauseStatus.value = response;
      }
    } else {
      res.toast();
    }
  }

  // 删除某条历史记录
  void delHistory(HistoryItemModel item) {
    _onDelete({item});
  }

  // 删除已看历史记录
  void onDelViewedHistory() {
    final viewedList = loadingState.value.dataOrNull
        ?.where((e) => e.progress == -1)
        .toSet();
    if (viewedList != null && viewedList.isNotEmpty) {
      _onDelete(viewedList);
    } else {
      SmartDialog.showToast('无已看记录');
    }
  }

  Future<void> _onDelete(Set<HistoryItemModel> removeList) async {
    SmartDialog.showLoading(msg: '请求中');
    final res = await UserHttp.delHistory(
      removeList
          .map((item) => '${item.history.business}_${item.kid}')
          .join(','),
      account: account,
    );
    SmartDialog.dismiss();
    if (res.isSuccess) {
      afterDelete(removeList);
      SmartDialog.showToast('已删除');
    } else {
      res.toast();
    }
  }

  // 删除选中的记录
  @override
  void onRemove() {
    showConfirmDialog(
      context: Get.context!,
      title: const Text('提示'),
      content: const Text('确认删除所选历史记录吗？'),
      onConfirm: () => _onDelete(allChecked.toSet()),
    );
  }

  @override
  Future<LoadingState<HistoryData>> customGetData() => UserHttp.historyList(
    type: type ?? 'all',
    max: max,
    viewAt: viewAt,
    cursor: cursor,
    account: account,
  );

  @override
  void onClose() {
    tabController?.dispose();
    super.onClose();
  }

  @override
  Future<void> onReload() {
    scrollController.jumpToTop();
    return super.onReload();
  }
}
