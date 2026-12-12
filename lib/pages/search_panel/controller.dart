import 'dart:async' show StreamSubscription, Timer;

import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/http/search.dart';
import 'package:piliplusplus/models/common/search/article_search_type.dart';
import 'package:piliplusplus/models/common/search/search_type.dart';
import 'package:piliplusplus/models/common/search/user_search_type.dart';
import 'package:piliplusplus/models/common/search/video_search_type.dart';
import 'package:piliplusplus/models/search/result.dart';
import 'package:piliplusplus/pages/common/common_list_controller.dart';
import 'package:piliplusplus/pages/search_result/controller.dart';
import 'package:piliplusplus/utils/extension/scroll_controller_ext.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';

class SearchPanelController<R extends SearchNumData<T>, T>
    extends CommonListController<R, T> {
  SearchPanelController({
    required this.keyword,
    required this.searchType,
    required this.tag,
  });
  final String tag;
  final String keyword;
  final SearchType searchType;
  SearchType get searchType_ => searchType;

  // sort
  // common
  String order = '';

  // video
  VideoDurationType? videoDurationType; // int duration
  VideoZoneType? videoZoneType; // int? tids;
  int? pubBegin;
  int? pubEnd;

  // user
  Rx<UserOrderType>? userOrderType;
  Rx<UserType>? userType;

  // article
  Rx<ArticleZoneType>? articleZoneType; // int? categoryId;

  SearchResultController? searchResultController;

  void onSortSearch({
    bool getBack = true,
    String? label,
  }) {
    if (getBack) Get.back();
    SmartDialog.dismiss();
    if (label != null) {
      SmartDialog.showToast("「$label」的筛选结果");
    }
    SmartDialog.showLoading(msg: 'loading');
    onReload().whenComplete(SmartDialog.dismiss);
  }

  StreamSubscription? _listener;

  void cancelListener() {
    _listener?.cancel();
    _listener = null;
  }

  @override
  void onInit() {
    super.onInit();
    try {
      searchResultController = Get.find<SearchResultController>(tag: tag);
      _listener = searchResultController!.toTopIndex.listen((index) {
        if (index == searchType.index) {
          scrollController.animToTop();
        }
      });
    } catch (_) {}
    queryData();
  }

  @override
  List<T>? getDataList(R response) {
    return response.list;
  }

  @override
  bool customHandleResponse(bool isRefresh, Success<R> response) {
    if (isRefresh) {
      searchResultController?.count[searchType.index] =
          response.response.numResults ?? 0;
    }
    return false;
  }

  String? gaiaVtoken;

  Timer? _timer;
  void _stopTimer() {
    if (_timer != null) {
      _timer!.cancel();
      _timer = null;
    }
  }

  @override
  Future<LoadingState<R>> customGetData() => SearchHttp.searchByType<R>(
    searchType: searchType_,
    keyword: keyword,
    page: page,
    order: order,
    duration: videoDurationType?.index,
    tids: videoZoneType?.tids,
    orderSort: userOrderType?.value.orderSort,
    userType: userType?.value.index,
    categoryId: articleZoneType?.value.categoryId,
    pubBegin: pubBegin,
    pubEnd: pubEnd,
    gaiaVtoken: gaiaVtoken,
    onSuccess: _onSuccess,
  );

  void _onSuccess(String gaiaVtoken) {
    this.gaiaVtoken = gaiaVtoken;
    _stopTimer();
    SmartDialog.showLoading(onDismiss: _stopTimer);
    _timer = Timer(const Duration(milliseconds: 500), _onRequery);
  }

  void _onRequery() {
    _stopTimer();
    SmartDialog.dismiss(status: .loading);
    if (!isClosed) replayQuery();
  }

  /// gaia 风控复查的重放：这是“必须执行”的请求，不能撞上在飞请求的
  /// `isLoading` 守卫被静默吞掉（旧实现丢重放 ⇒ 停在空/错误结果）。
  /// `isEnd` 同样要复位：`queryData(false)` 的守卫是 `isLoading || isEnd`，
  /// 翻页到末页后重放否则仍会被静默吞掉。复位后按原分页语义重发。
  @visibleForTesting
  Future<void> replayQuery() {
    isLoading = false;
    isEnd = false;
    beginReqGen();
    return queryData(page == 1);
  }

  @override
  Future<void> onReload() {
    scrollController.jumpToTop();
    return super.onReload();
  }

  @override
  void onClose() {
    _stopTimer();
    cancelListener();
    // 控制器销毁时若“gaia 复查”的 loading 弹窗还挂着，它再也不会被自动 dismiss。
    SmartDialog.dismiss(status: .loading);
    super.onClose();
  }
}
