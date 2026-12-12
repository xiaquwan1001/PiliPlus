import 'package:piliplusplus/grpc/bilibili/app/im/v1.pb.dart'
    show SessionPageType, SessionId, Session;
import 'package:piliplusplus/grpc/im.dart';
import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/http/msg.dart';
import 'package:piliplusplus/pages/common/common_list_controller.dart';
import 'package:piliplusplus/utils/accounts.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';

/// 本地列表删除的统一入口：按**条目身份**定位，而不是点击那一刻捕获的下标。
///
/// 请求在飞期间列表可能已被刷新、重排，或被 loadMore 又追加过别的条目；此时
/// 旧下标指向的是**另一条**记录，`removeAt(index)` 会删错行。身份也找不到就
/// no-op：服务器已经把那条删掉了，本地没有可删的行，宁可少删也不要删错。
///
/// 放在本文件是因为工具的宿主必须是本 lane SCOPE 内的文件：`lib/utils/**`
/// 属于别的 lane，新建文件则越界。
bool removeByIdentity<T>(List<T>? list, bool Function(T item) matches) {
  if (list == null) return false;
  final index = list.indexWhere(matches);
  if (index == -1) return false;
  list.removeAt(index);
  return true;
}

abstract class CommonWhisperController<R>
    extends CommonListController<R, Session> {
  SessionPageType get sessionPageType;

  Future<void> onRemove(int index, int talkerId) async {
    final res = await MsgHttp.removeMsg(talkerId);
    if (res.isSuccess) {
      // 形参 index 保留只为不改视图调用点（视图不在本 lane SCOPE），定位按身份。
      removeByIdentity(
        loadingState.value.dataOrNull,
        (e) => e.id.privateId.talkerUid.toInt() == talkerId,
      );
      loadingState.refresh();
      SmartDialog.showToast('删除成功');
    } else {
      res.toast();
    }
  }

  Future<void> onSetTop(
    Session item,
    int index,
    bool isTop,
    SessionId sessionId,
  ) async {
    final res = isTop
        ? await ImGrpc.unpinSession(sessionId: sessionId)
        : await ImGrpc.pinSession(sessionId: sessionId);

    if (res.isSuccess) {
      final list = loadingState.value.dataOrNull;
      item.isPinned = isTop ? false : true;
      if (!isTop && list != null) {
        // 置顶要从「当前列表里这条会话」的原位置搬过来：await 之后旧下标可能
        // 已经指向别的会话，按身份重新定位，找不到就不搬（不静默搬错行）。
        final from = list.indexWhere(
          (e) => e.id.privateId.talkerUid == item.id.privateId.talkerUid,
        );
        if (from != -1) {
          list.insert(0, list.removeAt(from));
        }
      }
      loadingState.refresh();
      SmartDialog.showToast('${isTop ? '移除' : ''}置顶成功');
    } else {
      res.toast();
    }
  }

  Future<void> onSetMute(Session item, bool isMuted, Int64 talkerUid) async {
    final res = await MsgHttp.setMsgDnd(
      uid: Accounts.main.mid,
      setting: isMuted ? 0 : 1,
      dndUid: talkerUid,
    );
    if (res.isSuccess) {
      item.isMuted = !isMuted;
      loadingState.refresh();
      SmartDialog.showToast('设置成功');
    } else {
      res.toast();
    }
  }

  Future<void> onClearUnread() async {
    final res = await ImGrpc.clearUnread(pageType: sessionPageType);
    if (res.isSuccess) {
      if (loadingState.value case Success(:final response)) {
        if (response != null && response.isNotEmpty) {
          for (final item in response) {
            if (item.hasUnread()) {
              item.clearUnread();
            }
          }
          loadingState.refresh();
        }
      }
      SmartDialog.showToast('已标记为已读');
    } else {
      res.toast();
    }
  }

  Future<void> onDeleteList() async {
    final res = await ImGrpc.deleteSessionList(pageType: sessionPageType);
    if (res.isSuccess) {
      loadingState.value = const Success(null);
    } else {
      res.toast();
    }
  }
}
