import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/http/user.dart';
import 'package:piliplusplus/models_new/follow/data.dart';
import 'package:piliplusplus/pages/follow_type/controller.dart';

class FollowedController extends FollowTypeController {
  @override
  Future<LoadingState<FollowData>> customGetData() =>
      UserHttp.followedUp(mid: mid, pn: page);
}
