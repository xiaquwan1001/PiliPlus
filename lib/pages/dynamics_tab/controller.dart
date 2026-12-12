import 'package:piliplusplus/http/dynamics.dart';
import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/http/msg.dart';
import 'package:piliplusplus/models/common/dynamic/dynamics_type.dart';
import 'package:piliplusplus/models/dynamics/result.dart';
import 'package:piliplusplus/pages/common/common_controller.dart';
import 'package:piliplusplus/pages/common/common_list_controller.dart';
import 'package:piliplusplus/pages/common/common_whisper_controller.dart'
    show removeByIdentity;
import 'package:piliplusplus/pages/dynamics/controller.dart';
import 'package:piliplusplus/pages/main/controller.dart';
import 'package:piliplusplus/services/account_service.dart';
import 'package:piliplusplus/utils/extension/scroll_controller_ext.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';

class DynamicsTabController
    extends CommonListController<DynamicsDataModel, DynamicItemModel>
    with AccountMixin, RefreshImplMixin {
  DynamicsTabController({required this.dynamicsType});
  final DynamicsTabType dynamicsType;

  String? offset;

  late final mainController = Get.find<MainController>();
  final dynamicsController = Get.find<DynamicsController>();

  @override
  void onInit() {
    super.onInit();
    queryData();
  }

  @override
  Future<void> onRefresh() {
    if (dynamicsType == .all) {
      mainController.setDynCount();
    }
    offset = null;
    return super.onRefresh();
  }

  @override
  List<DynamicItemModel>? getDataList(DynamicsDataModel response) {
    offset = response.offset;
    return response.items;
  }

  @override
  Future<LoadingState<DynamicsDataModel>> customGetData() =>
      DynamicsHttp.followDynamic(
        offset: offset,
        type: dynamicsType,
        hostMid: dynamicsController.hostMid,
        tempBannedList: dynamicsController.tempBannedList,
      );

  Future<void> onRemove(int index, dynamic dynamicId) async {
    final res = await MsgHttp.removeDynamic(dynIdStr: dynamicId);
    if (res.isSuccess) {
      // 形参 index 保留只为不改视图调用点（`dynamics_tab/view.dart` 不在本 lane
      // SCOPE），定位按动态自身的 id_str。
      removeByIdentity(
        loadingState.value.dataOrNull,
        (e) => e.idStr == dynamicId,
      );
      loadingState.refresh();
      SmartDialog.showToast('删除成功');
    } else {
      res.toast();
    }
  }

  @override
  Future<void> onReload() {
    scrollController.jumpToTop();
    return super.onReload();
  }

  void onBlock(int index) {
    if (dynamicsType == .up) return;
    final list = loadingState.value.dataOrNull;
    // 视图只给下标（`dynamics_tab/view.dart:105`，本 lane 不可改）：先按下标取回
    // 那一行的身份，再按身份删除；列表已缩短/下标越界就 no-op，不再抛 RangeError。
    if (list == null || index < 0 || index >= list.length) return;
    final idStr = list[index].idStr;
    removeByIdentity(list, (e) => e.idStr == idStr);
    loadingState.refresh();
  }

  void onUnfold(DynamicItemModel item, int index) {
    try {
      final list = loadingState.value.dataOrNull;
      if (list == null) return;
      final ids = item.modules.moduleFold!.ids!;
      final flag = index + ids.length + 1;
      for (int i = index + 1; i < flag; i++) {
        list[i].visible = true;
      }
      item.modules.moduleFold = null;
      loadingState.refresh();
    } catch (_) {}
  }

  @override
  void onChangeAccount(bool isLogin) => onReload();
}
