import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/http/member.dart';
import 'package:piliplusplus/models/common/follow_order_type.dart';
import 'package:piliplusplus/pages/common/common_whisper_controller.dart'
    show removeByIdentity;
import 'package:piliplusplus/models/member/tags.dart';
import 'package:piliplusplus/pages/follow/child/child_controller.dart';
import 'package:piliplusplus/utils/accounts.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:piliplusplus/utils/storage_key.dart';
import 'package:piliplusplus/utils/storage_pref.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class FollowController extends GetxController with GetTickerProviderStateMixin {
  final String tag;
  FollowController(this.tag);

  int? _argMid;

  /// 每次现取：没指定 mid（看自己的关注）时跟当前主账号走，切号后自动是新账号
  int get mid => _argMid ?? Accounts.main.mid;

  /// 是否在看「自己」的关注：由 [mid] 与当前主账号现算，不保留 onInit 时的快照
  bool get isOwner => mid == Accounts.main.mid;

  late final RxnString name;

  late final Rx<LoadingState> followState = LoadingState.loading().obs;
  late final RxList<MemberTagItemModel> tabs = <MemberTagItemModel>[].obs;
  TabController? tabController;

  late final Rx<FollowOrderType> orderType = Pref.followOrderType.obs;

  void toggleOrderType() {
    final FollowOrderType type = orderType.value == .def ? .attention : .def;
    orderType.value = type;
    for (var e in tabs) {
      try {
        Get.find<FollowChildController>(tag: '$tag${e.tagid}').onReload();
      } catch (_) {}
    }
    GStorage.setting.put(SettingBoxKey.followOrderType, type.index);
  }

  @override
  void onInit() {
    super.onInit();
    final Map? args = Get.arguments;
    _argMid = args?['mid'];
    if (isOwner) {
      queryFollowUpTags();
    } else {
      final String? name = args?['name'];
      this.name = RxnString(name);
      if (name == null) {
        _queryUserName();
      }
    }
  }

  Future<void> _queryUserName() async {
    final res = await MemberHttp.memberCardInfo(mid: mid);
    name.value = res.dataOrNull?.card?.name;
  }

  Future<void> queryFollowUpTags() async {
    final res = await MemberHttp.followUpTags();
    if (res case Success(:final response)) {
      tabs
        ..assign(MemberTagItemModel(name: '全部关注'))
        ..addAll(response);
      onInitTab();
      followState.value = Success(tabs.hashCode);
    } else {
      followState.value = res;
    }
  }

  void onInitTab() {
    int initialIndex = 0;
    if (tabController != null) {
      initialIndex = tabController!.index.clamp(0, tabs.length - 1);
      tabController!.dispose();
    }
    tabController = TabController(
      initialIndex: initialIndex,
      length: tabs.length,
      vsync: this,
    );
  }

  void onCreateFavTag(({int tagid, String tagName}) res) {
    if (isClosed) return;
    if (followState.value.isSuccess) {
      tabs.add(MemberTagItemModel.fromCreate(res));
      onInitTab();
      followState.refresh();
    } else {
      followState.value = LoadingState.loading();
      queryFollowUpTags();
    }
  }

  Future<void> onUpdateTag(MemberTagItemModel item, String tagName) async {
    final res = await MemberHttp.updateFollowTag(item.tagid!, tagName);
    if (res.isSuccess) {
      item.name = tagName;
      tabs.refresh();
      SmartDialog.showToast('修改成功');
    } else {
      res.toast();
    }
  }

  Future<void> onDelTag(int index, int tagid) async {
    final res = await MemberHttp.delFollowTag(tagid);
    if (res.isSuccess) {
      // 标签列表可能已被刷新重排，按 tagid 定位（F2-05）。
      removeByIdentity(tabs, (e) => e.tagid == tagid);
      onInitTab();
      followState.refresh();
      SmartDialog.showToast('删除成功');
    } else {
      res.toast();
    }
  }

  @override
  void onClose() {
    tabController?.dispose();
    tabController = null;
    super.onClose();
  }
}
