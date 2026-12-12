import 'package:piliplusplus/http/dynamics.dart';
import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/models_new/dynamic/dyn_topic_top/topic_item.dart';
import 'package:piliplusplus/pages/common/common_list_controller.dart';

class DynTopicRcmdController
    extends CommonListController<List<TopicItem>?, TopicItem> {
  @override
  void onInit() {
    super.onInit();
    queryData();
  }

  @override
  Future<LoadingState<List<TopicItem>?>> customGetData() =>
      DynamicsHttp.dynTopicRcmd();
}
