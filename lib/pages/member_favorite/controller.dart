import 'package:piliplusplus/http/api.dart';
import 'package:piliplusplus/http/fav.dart';
import 'package:piliplusplus/http/init.dart';
import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/models_new/space/space_fav/data.dart';
import 'package:piliplusplus/models_new/space/space_fav/list.dart';
import 'package:piliplusplus/pages/common/common_data_controller.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class MemberFavoriteCtr
    extends CommonDataController<List<SpaceFavData>?, List<SpaceFavData>?> {
  MemberFavoriteCtr({required this.mid});

  final int mid;

  late int favPage = 2;
  bool _favExpand = true;
  final RxBool favEnd = true.obs;
  final Rx<SpaceFavData> favState = SpaceFavData().obs;

  late int subPage = 2;
  bool _subExpand = true;
  final RxBool subEnd = true.obs;
  final Rx<SpaceFavData> subState = SpaceFavData().obs;

  bool isExpand(bool isFav) {
    return isFav ? _favExpand : _subExpand;
  }

  void setExpand(bool isFav) {
    if (isFav) {
      flag = _favExpand;
      _favExpand = !_favExpand;
    } else {
      _subExpand = !_subExpand;
    }
  }

  bool flag = false;

  @override
  void onInit() {
    super.onInit();
    queryData();
  }

  @override
  Future<void> onRefresh() {
    // 刷新会把页号打回第 2 页：同时换一代，在飞的 loadMore 响应回来时直接丢弃，
    // 否则它会把第 N 页拼到刚刷新完的列表后面（F2-07）。
    _gen++;
    favPage = 2;
    subPage = 2;
    return super.onRefresh();
  }

  /// loadMore 闸门与代际（F2-07）：双触底 / 刷新交叉时的重复页、丢页、错拼都由
  /// 这两个字段拦住，而不是靠「页号先加后拼」。
  bool _favLoading = false;
  bool _subLoading = false;
  int _gen = 0;

  @override
  bool customHandleResponse(
    bool isRefresh,
    Success<List<SpaceFavData>?> response,
  ) {
    try {
      List<SpaceFavData> res = response.response!;
      favState.value = res.first;
      subState.value = res[1];

      favEnd.value =
          (res.first.mediaListResponse?.count ?? -1) <=
          (res.first.mediaListResponse?.list?.length ?? -1);
      subEnd.value =
          (res[1].mediaListResponse?.count ?? -1) <=
          (res[1].mediaListResponse?.list?.length ?? -1);
    } catch (e) {
      if (kDebugMode) debugPrint(e.toString());
    }
    loadingState.value = response;
    return true;
  }

  Future<void> userFavFolder() async {
    if (_favLoading) return;
    _favLoading = true;
    final gen = _gen;
    final page = favPage;
    try {
      final res = await Request().get(
        Api.userFavFolder,
        queryParameters: {'pn': page, 'ps': 20, 'up_mid': mid},
      );
      if (gen != _gen) return;
      if (res.data['code'] == 0) {
        final data = res.data['data'];
        if (data != null) {
          favEnd.value = data['has_more'] == false;
          final list = (data['list'] as List<dynamic>?)
              ?.map((item) => SpaceFavItemModel.fromJson(item))
              .toList();
          if (list != null && list.isNotEmpty) {
            favState
              ..value.mediaListResponse!.list!.addAll(list)
              ..refresh();
            // 页号只在拼接成功后推进（F2-07）。
            favPage = page + 1;
          } else {
            favEnd.value = true;
          }
        } else {
          favEnd.value = true;
        }
      } else {
        SmartDialog.showToast('${res.data['message']}');
      }
    } catch (_) {
      SmartDialog.showToast('加载失败，请重试');
    } finally {
      _favLoading = false;
    }
  }

  Future<void> userSubFolder() async {
    if (_subLoading) return;
    _subLoading = true;
    final gen = _gen;
    final page = subPage;
    try {
      final res = await Request().get(
        Api.userSubFolder,
        queryParameters: {
          'up_mid': mid,
          'ps': 20,
          'pn': page,
          'platform': 'web',
        },
      );
      if (gen != _gen) return;
      if (res.data['code'] == 0) {
        final data = res.data['data'];
        if (data != null) {
          subEnd.value = data['has_more'] == false;
          final list = (data['list'] as List<dynamic>?)
              ?.map((item) => SpaceFavItemModel.fromJson(item))
              .toList();
          if (list != null && list.isNotEmpty) {
            subState
              ..value.mediaListResponse!.list!.addAll(list)
              ..refresh();
            subPage = page + 1;
          } else {
            subEnd.value = true;
          }
        } else {
          subEnd.value = true;
        }
      } else {
        SmartDialog.showToast('${res.data['message']}');
      }
    } catch (_) {
      SmartDialog.showToast('加载失败，请重试');
    } finally {
      _subLoading = false;
    }
  }

  @override
  Future<LoadingState<List<SpaceFavData>?>> customGetData() =>
      FavHttp.spaceFav(mid: mid);
}
