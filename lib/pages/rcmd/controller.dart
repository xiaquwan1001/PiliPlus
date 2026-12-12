import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/http/video.dart';
import 'package:piliplusplus/models/common/rcmd_source.dart';
import 'package:piliplusplus/pages/common/common_controller.dart'
    show RefreshImplMixin;
import 'package:piliplusplus/pages/common/common_list_controller.dart';
import 'package:piliplusplus/utils/extension/scroll_controller_ext.dart';
import 'package:piliplusplus/utils/storage_pref.dart';

/// 首页推荐刷新失败时的处理决策（纯函数，便于单测）。
///
/// 只有“开启保留上次推荐”**且确实有旧列表**时才让旧数据继续展示；
/// 否则（包括首次加载失败、无旧数据）必须交回基类置 Error——
/// 旧实现无条件返回 true，首刷失败会停在 Loading（假成功）。
bool shouldKeepLastData({
  required bool enableSaveLastData,
  required bool hasData,
}) => enableSaveLastData && hasData;

class RcmdController extends CommonListController with RefreshImplMixin {
  late bool enableSaveLastData = Pref.enableSaveLastData;

  /// 可在设置页切换后立即生效，无需重启
  RcmdSource rcmdSource = Pref.rcmdSource;

  int? lastRefreshAt;
  late bool savedRcmdTip = Pref.savedRcmdTip;

  @override
  bool get isEnd => false;

  /// `handleError` 只在“保留旧数据”时返回 true；关掉保留开关后必须让基类
  /// 真正走 `Error`，否则 `enableSaveLastData == false && 有旧列表` 会被基类的
  /// “刷新失败保留上次内容”分支悄悄兜住，设置项形同无效。
  @override
  bool get keepDataOnRefreshError => enableSaveLastData;

  @override
  void onInit() {
    super.onInit();
    page = 0;
    queryData();
  }

  @override
  Future<LoadingState> customGetData() {
    return switch (rcmdSource) {
      RcmdSource.app => VideoHttp.rcmdVideoListApp(freshIdx: page),
      // 桌面端：与官方 Windows 客户端一致，每次请求 30 条
      RcmdSource.desktop => VideoHttp.rcmdVideoList(
        freshIdx: page,
        ps: 30,
        desktop: true,
      ),
      RcmdSource.web => VideoHttp.rcmdVideoList(freshIdx: page, ps: 20),
    };
  }

  @override
  bool handleError(String? errMsg) {
    final hasData = switch (loadingState.value) {
      Success(:final response) => response is List && response.isNotEmpty,
      _ => false,
    };
    return shouldKeepLastData(
      enableSaveLastData: enableSaveLastData,
      hasData: hasData,
    );
  }

  @override
  void handleListResponse(List dataList) {
    if (enableSaveLastData && page == 0) {
      if (loadingState.value case Success(:final response)) {
        if (response != null && response.isNotEmpty) {
          if (savedRcmdTip) {
            lastRefreshAt = dataList.length;
          }
          if (response.length > 200) {
            dataList.addAll(response.take(50));
          } else {
            dataList.addAll(response);
          }
        }
      }
    }
  }

  @override
  Future<void> onRefresh() {
    page = 0;
    isEnd = false;
    return queryData();
  }

  void toTopAndRefresh() {
    scrollController.jumpToTop();
    showRefresh();
  }
}
