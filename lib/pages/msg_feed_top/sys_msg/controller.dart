import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/http/msg.dart';
import 'package:piliplusplus/models_new/msg/msg_sys/data.dart';
import 'package:piliplusplus/pages/common/common_list_controller.dart';
import 'package:piliplusplus/pages/common/common_whisper_controller.dart'
    show removeByIdentity;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';

class SysMsgController
    extends CommonListController<List<MsgSysItem>?, MsgSysItem> {
  int? cursor;

  @override
  void onInit() {
    super.onInit();
    queryData();
  }

  @override
  void handleListResponse(List<MsgSysItem> dataList) {
    if (cursor == null) {
      msgSysUpdateCursor(dataList.first.cursor);
    }
    cursor = dataList.last.cursor;
  }

  void msgSysUpdateCursor(int? cursor) {
    if (cursor != null) {
      MsgHttp.msgSysUpdateCursor(cursor);
    }
  }

  @override
  Future<void> onRefresh() {
    cursor = null;
    return super.onRefresh();
  }

  Future<void> onRemove(dynamic id, int index) async {
    try {
      final res = await MsgHttp.delSysMsg(id);
      if (res.isSuccess) {
        // 形参 index 只为不改视图调用点；定位按系统消息自身的 id（F2-05）。
        if (removeByIdentity(
          loadingState.value.dataOrNull,
          (e) => e.id == id,
        )) {
          loadingState.refresh();
        }
        SmartDialog.showToast('删除成功');
      } else {
        res.toast();
      }
    } catch (_) {}
  }

  @override
  Future<LoadingState<List<MsgSysItem>?>> customGetData() =>
      MsgHttp.msgFeedNotify(cursor: cursor);
}
