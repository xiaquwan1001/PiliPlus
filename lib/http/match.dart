import 'package:piliplusplus/http/api.dart';
import 'package:piliplusplus/http/error_msg.dart';
import 'package:piliplusplus/http/init.dart';
import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/models_new/match/match_info/contest.dart';
import 'package:piliplusplus/models_new/match/match_info/data.dart';

abstract final class MatchHttp {
  static Future<LoadingState<MatchContest?>> matchInfo(Object cid) async {
    final res = await Request().get(
      Api.matchInfo,
      queryParameters: {'cid': cid, 'platform': 2},
    );
    if (res.data['code'] == 0) {
      return Success(MatchInfoData.fromJson(res.data['data']).contest);
    } else {
      return apiError(res.data);
    }
  }
}
