import 'package:piliplusplus/http/api.dart';
import 'package:piliplusplus/http/error_msg.dart';
import 'package:piliplusplus/http/init.dart';
import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/models/user/danmaku_block.dart';
import 'package:piliplusplus/utils/accounts.dart';
import 'package:dio/dio.dart';

abstract final class DanmakuFilterHttp {
  static Future<LoadingState<DanmakuBlockDataModel>> danmakuFilter() async {
    final res = await Request().get(Api.danmakuFilter);
    if (res.data['code'] == 0) {
      return Success(DanmakuBlockDataModel.fromJson(res.data['data']));
    } else {
      return apiError(res.data);
    }
  }

  static Future<LoadingState<void>> danmakuFilterDel({required int ids}) async {
    final res = await Request().post(
      Api.danmakuFilterDel,
      data: {'ids': ids, 'csrf': Accounts.main.csrf},
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
    if (res.data['code'] == 0) {
      return const Success(null);
    } else {
      return apiError(res.data);
    }
  }

  static Future<LoadingState<SimpleRule>> danmakuFilterAdd({
    required String filter,
    required int type,
  }) async {
    final res = await Request().post(
      Api.danmakuFilterAdd,
      data: {'type': type, 'filter': filter, 'csrf': Accounts.main.csrf},
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
    if (res.data['code'] == 0) {
      return Success(SimpleRule.fromJson(res.data['data']));
    } else {
      return apiError(res.data);
    }
  }
}
