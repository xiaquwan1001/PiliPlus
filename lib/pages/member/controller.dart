import 'dart:math';

import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/http/member.dart';
import 'package:piliplusplus/http/user.dart';
import 'package:piliplusplus/http/video.dart';
import 'package:piliplusplus/models/common/member/tab_type.dart';
import 'package:piliplusplus/models/model_owner.dart';
import 'package:piliplusplus/models_new/space/space/data.dart';
import 'package:piliplusplus/models_new/space/space/elec.dart';
import 'package:piliplusplus/models_new/space/space/live.dart';
import 'package:piliplusplus/models_new/space/space/reservation_card_list.dart';
import 'package:piliplusplus/models_new/space/space/setting.dart';
import 'package:piliplusplus/models_new/space/space/tab2.dart';
import 'package:piliplusplus/pages/common/common_data_controller.dart';
import 'package:piliplusplus/utils/accounts.dart';
import 'package:piliplusplus/utils/accounts/account.dart';
import 'package:piliplusplus/utils/extension/nested_scroll_ext.dart';
import 'package:piliplusplus/utils/request_utils.dart';
import 'package:piliplusplus/utils/share_utils.dart';
import 'package:piliplusplus/utils/storage_pref.dart';
import 'package:extended_nested_scroll_view/extended_nested_scroll_view.dart'
    show ExtendedNestedScrollViewState;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 空间页失败降级决策（纯函数，便于单测）：仍有可展示的空间数据就保留，
/// 否则交给基类进入 Error（真正的错误页 + 重试）。
bool shouldKeepMemberData(SpaceData? data) => data != null;

class MemberController extends CommonDataController<SpaceData, SpaceData?>
    with GetTickerProviderStateMixin {
  MemberController({required this.mid});
  int mid;
  String? username;
  String? userAvatar;

  /// 每次现取：空间页的「是不是我 / 是否登录」判定跟当前主账号走
  Account get account => Accounts.main;

  Live? live;
  int? silence;

  int? isFollowed; // 被关注
  RxInt relation = 0.obs;
  bool get isFollow {
    final relation = this.relation.value;
    return relation != 0 && relation != 128 && relation != -1;
  }

  SpaceSetting? spaceSetting;
  List<SpaceTab2>? tab2;
  late List<Tab> tabs;
  TabController? tabController;
  RxInt contributeInitialIndex = 0.obs;

  bool? hasSeasonOrSeries;

  List<ElecItem>? charges;
  int? chargeCount;
  bool get hasCharge => chargeCount != null && chargeCount! > 0;

  int? medal;
  List<Owner>? guards;
  Object? guardCount;
  bool get hasGuard => guards?.isNotEmpty ?? false;

  List<ReservationCardItem>? reserves;

  final fromViewAid = Get.parameters['from_view_aid'];

  final scrollKey = GlobalKey<ExtendedNestedScrollViewState>();

  @override
  void onInit() {
    super.onInit();
    queryData();
  }

  @override
  bool customHandleResponse(bool isRefresh, Success<SpaceData> response) {
    final data = response.response;
    final card = data.card;
    username = card?.name ?? '';
    userAvatar = card?.face;

    isFollowed = card?.relation?.isFollowed;

    // charge
    final elec = data.elec;
    charges = elec?.list;
    chargeCount = elec?.total;
    // guard
    final guard = data.guard;
    guards = guard?.item;
    guardCount = guard?.count;
    // medal
    medal = data.medal;

    reserves = data.reservationCardList;

    switch (data.relation) {
      case -1:
        relation.value = 128;
      case -999:
        if (data.guestRelation == -1) {
          relation.value = -1;
        }
      default:
        relation.value = card?.relation?.isFollow == 1
            ? data.relSpecial == 1
                  ? -10
                  : card?.relation?.status ?? 2
            : data.relation ?? 0;
    }
    tab2 = data.tab2;
    live = data.live;
    silence = card?.silence;
    if ((data.ugcSeason?.count != null && data.ugcSeason?.count != 0) ||
        data.series?.item?.isNotEmpty == true) {
      hasSeasonOrSeries = true;
    }
    tab2?.retainWhere((item) => MemberTabType.contains(item.param!));
    if (tab2?.isNotEmpty == true) {
      if (data.hasItem != true && tab2!.first.param == 'home') {
        // remove empty home tab
        tab2!.removeAt(0);
      }
      if (tab2!.isNotEmpty) {
        int initialIndex = -1;
        // 刷新成功不该把用户从当前 Tab 弹回默认（F2-06）：旧 controller 还在且
        // 下标在范围内时沿用，只有首次加载 / 越界才回退到 Pref 与 defaultTab。
        final currentIndex = tabController?.index;
        if (currentIndex != null &&
            currentIndex >= 0 &&
            currentIndex < tab2!.length) {
          initialIndex = currentIndex;
        }
        MemberTabType memberTab = Pref.memberTab;
        if (initialIndex == -1 && memberTab != MemberTabType.def) {
          initialIndex = tab2!.indexWhere((item) {
            return item.param == memberTab.name;
          });
        }
        if (initialIndex == -1) {
          if (data.defaultTab == 'video') {
            data.defaultTab = 'contribute';
          }
          initialIndex = tab2!.indexWhere((item) {
            return item.param == data.defaultTab;
          });
        }
        tabs = tab2!
            .map(
              (item) => Tab(
                child: Text(item.title ?? '', softWrap: false, overflow: .fade),
              ),
            )
            .toList();
        tabController?.dispose();
        tabController = TabController(
          vsync: this,
          length: tabs.length,
          initialIndex: max(0, initialIndex),
        );
      }
    }
    if (mid == account.mid) {
      spaceSetting = data.setting;
    }
    loadingState.value = response;
    return true;
  }

  @override
  bool handleError(String? errMsg) {
    // 刷新失败：已有空间数据就保留（基类会朋一次提示），不再把错误文本塞进用户名，
    // 也不再 dispose/重建 TabController（那会把用户当前 tab 重置回 0）。
    if (shouldKeepMemberData(loadingState.value.dataOrNull)) return true;
    // 首次加载失败：交回基类置 Error，由错误页的“重试”（onReload）真正重发，
    // 而不是降级成一个没有数据的“空空间”。
    return false;
  }

  @override
  Future<LoadingState<SpaceData>> customGetData() =>
      MemberHttp.space(mid: mid, fromViewAid: fromViewAid);

  void blockUser(BuildContext context) {
    if (!account.isLogin) {
      Pref.setBlackMid(mid);
      SmartDialog.showToast('屏蔽成功');
      return;
    }
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('提示'),
        content: Text(relation.value != 128 ? '确定拉黑UP主?' : '从黑名单移除UP主'),
        actions: [
          TextButton(
            onPressed: () {
              Get.back();
              Pref.setBlackMid(mid);
            },
            child: const Text('本地屏蔽'),
          ),
          TextButton(
            onPressed: Get.back,
            child: Text(
              '取消',
              style: TextStyle(color: Theme.of(context).colorScheme.outline),
            ),
          ),
          TextButton(
            onPressed: () {
              Get.back();
              _onBlock();
            },
            child: const Text('确认'),
          ),
        ],
      ),
    );
  }

  void shareUser() {
    ShareUtils.shareText('https://space.bilibili.com/$mid');
  }

  Future<void> _onBlock() async {
    final isBlocked = relation.value == 128;
    final res = await VideoHttp.relationMod(
      mid: mid,
      act: isBlocked ? 6 : 5,
      reSrc: 11,
    );
    if (res.isSuccess) {
      relation.value = isBlocked ? 0 : 128;
    }
  }

  void onFollow(BuildContext context) {
    if (mid == account.mid) {
      Get.toNamed('/editProfile');
    } else if (relation.value == 128) {
      _onBlock();
    } else {
      if (!account.isLogin) {
        SmartDialog.showToast('账号未登录');
        return;
      }
      RequestUtils.actionRelationMod(
        context: context,
        mid: mid,
        isFollow: isFollow,
        afterMod: (attribute) => relation.value = attribute,
      );
    }
  }

  @override
  void onClose() {
    tabController?.dispose();
    super.onClose();
  }

  Future<void> onRemoveFan() async {
    final res = await VideoHttp.relationMod(mid: mid, act: 7, reSrc: 11);
    if (res.isSuccess) {
      isFollowed = null;
      if (relation.value == 4) {
        relation.value = 2;
      }
      SmartDialog.showToast('移除成功');
    } else {
      res.toast();
    }
  }

  void onTapTab(int value) {
    if (tabController?.indexIsChanging == false) {
      scrollKey.currentState?.animToTop();
    }
  }

  Future<void> vipExpAdd() async {
    final res = await UserHttp.vipExpAdd();
    if (res.isSuccess) {
      SmartDialog.showToast('领取成功');
    } else {
      res.toast();
    }
  }
}
