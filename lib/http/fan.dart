import 'package:piliplusplus/http/api.dart';
import 'package:piliplusplus/http/error_msg.dart';
import 'package:piliplusplus/http/init.dart';
import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/models_new/follow/data.dart';

abstract final class FanHttp {
  static Future<LoadingState<FollowData>> fans({
    int? vmid,
    int? pn,
    int ps = 20,
    String? orderType,
  }) async {
    final res = await Request().get(
      Api.fans,
      queryParameters: {
        // 可选参数用 null-aware 元素：直接写 `'vmid': vmid` 会在 dio 的
        // `urlEncodeQueryMap` 里编成裸键（`vmid&pn&ps=20`），B 站会当成空串
        // 而不是「不传」（B4-12）。
        'vmid': ?vmid,
        'pn': ?pn,
        'ps': ps,
        'order': 'desc',
        'order_type': ?orderType,
      },
    );
    if (res.data['code'] == 0) {
      return Success(FollowData.fromJson(res.data['data']));
    } else {
      return apiError(res.data);
    }
  }
}
