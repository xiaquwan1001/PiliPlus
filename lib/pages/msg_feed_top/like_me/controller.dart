import 'package:piliplusplus/common/widgets/pair.dart';
import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/http/msg.dart';
import 'package:piliplusplus/models_new/msg/msg_like/data.dart';
import 'package:piliplusplus/models_new/msg/msg_like/item.dart';
import 'package:piliplusplus/pages/common/common_data_controller.dart';
import 'package:piliplusplus/pages/common/common_whisper_controller.dart'
    show removeByIdentity;
import 'package:piliplusplus/utils/extension/iterable_ext.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';

class LikeMeController
    extends
        CommonDataController<
          MsgLikeData,
          Pair<List<MsgLikeItem>, List<MsgLikeItem>>
        > {
  int? cursor;
  int? cursorTime;

  bool isEnd = false;

  @override
  void onInit() {
    super.onInit();
    queryData();
  }

  @override
  Future<void> queryData([bool isRefresh = true]) {
    if (!isRefresh && isEnd) {
      return Future.syncValue(null);
    }
    return super.queryData(isRefresh);
  }

  @override
  bool customHandleResponse(bool isRefresh, Success<MsgLikeData> response) {
    MsgLikeData data = response.response;
    final nextCursorId = data.total?.cursor?.id;
    final nextCursorTime = data.total?.cursor?.time;
    if (!isRefresh &&
        nextCursorId != null &&
        nextCursorId == cursor &&
        nextCursorTime == cursorTime) {
      // 与上一次请求同一 cursor：这一页已经插入过（重复请求的第二份响应），
      // 再 insertAll 只会在列表里成对复制条目，直接丢弃。
      return true;
    }
    if (data.total?.cursor?.isEnd == true ||
        data.total?.items.isNullOrEmpty == true) {
      isEnd = true;
    }
    cursor = data.total?.cursor?.id;
    cursorTime = data.total?.cursor?.time;
    List<MsgLikeItem> latest = data.latest?.items ?? <MsgLikeItem>[];
    List<MsgLikeItem> total = data.total?.items ?? <MsgLikeItem>[];
    if (!isRefresh) {
      if (loadingState.value case Success(:final response)) {
        latest.insertAll(0, response.first);
        total.insertAll(0, response.second);
      }
    }
    loadingState.value = Success(Pair(first: latest, second: total));
    return true;
  }

  @override
  Future<void> onRefresh() {
    cursor = null;
    cursorTime = null;
    return super.onRefresh();
  }

  @override
  Future<LoadingState<MsgLikeData>> customGetData() =>
      MsgHttp.msgFeedLikeMe(cursor: cursor, cursorTime: cursorTime);

  Future<void> onRemove(dynamic id, int index, bool isLatest) async {
    try {
      final res = await MsgHttp.delMsgfeed(0, id);
      if (res.isSuccess) {
        // 形参 index 保留只为不改视图调用点（`like_me/view.dart` 不在本 lane
        // SCOPE），定位按赞消息自身的 id。
        final pair = loadingState.value.dataOrNull;
        if (pair != null) {
          removeByIdentity(
            isLatest ? pair.first : pair.second,
            (e) => e.id == id,
          );
          loadingState.refresh();
        }
        SmartDialog.showToast('删除成功');
      } else {
        res.toast();
      }
    } catch (_) {}
  }

  Future<void> onSetNotice(MsgLikeItem item, bool isNotice) async {
    int noticeState = isNotice ? 1 : 0;
    final res = await MsgHttp.msgSetNotice(
      id: item.id!,
      noticeState: noticeState,
    );
    if (res.isSuccess) {
      item.noticeState = noticeState;
      loadingState.refresh();
      SmartDialog.showToast('设置成功');
    } else {
      res.toast();
    }
  }
}
