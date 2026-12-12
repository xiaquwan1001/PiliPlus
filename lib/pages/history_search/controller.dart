import 'package:piliplusplus/common/widgets/dialog/dialog.dart';
import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/http/user.dart';
import 'package:piliplusplus/models_new/history/data.dart';
import 'package:piliplusplus/models_new/history/list.dart';
import 'package:piliplusplus/pages/common/multi_select/base.dart';
import 'package:piliplusplus/pages/common/search/common_search_controller.dart';
import 'package:piliplusplus/pages/common/common_whisper_controller.dart'
    show removeByIdentity;
import 'package:piliplusplus/utils/accounts.dart';
import 'package:piliplusplus/utils/accounts/account.dart';
import 'package:flutter/widgets.dart' show Text;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';

class HistorySearchController
    extends CommonSearchController<HistoryData, HistoryItemModel>
    with CommonMultiSelectMixin<HistoryItemModel>, DeleteItemMixin {
  @override
  Future<LoadingState<HistoryData>> customGetData() => UserHttp.searchHistory(
    pn: page,
    keyword: editController.value.text,
    account: account,
  );

  @override
  List<HistoryItemModel>? getDataList(HistoryData response) {
    return response.list;
  }

  /// 每次现取：切号后历史查询/删除发出去的就是新账号
  Account get account => Accounts.history;

  Future<void> onDelHistory(int index, kid, String business) async {
    final res = await UserHttp.delHistory('${business}_$kid', account: account);
    if (res.isSuccess) {
      // 下标会被刷新/重排弄脏，按历史条目自身的 kid 定位（F2-05）。
      if (removeByIdentity(
        loadingState.value.dataOrNull,
        (e) => e.kid == kid,
      )) {
        loadingState.refresh();
      }
      SmartDialog.showToast('已删除');
    } else {
      res.toast();
    }
  }

  @override
  void onRemove() {
    showConfirmDialog(
      context: Get.context!,
      title: const Text('提示'),
      content: const Text('确认删除所选历史记录吗？'),
      onConfirm: () async {
        SmartDialog.showLoading(msg: '请求中');
        final removeList = allChecked.toSet();
        final response = await UserHttp.delHistory(
          removeList
              .map((item) => '${item.history.business!}_${item.kid!}')
              .join(','),
          account: account,
        );
        if (response.isSuccess) {
          afterDelete(removeList);
          SmartDialog.showToast('已删除');
        } else {
          response.toast();
        }
        SmartDialog.dismiss();
      },
    );
  }
}
