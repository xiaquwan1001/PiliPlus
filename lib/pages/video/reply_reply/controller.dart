import 'dart:async';
import 'dart:collection';

import 'package:piliplusplus/grpc/bilibili/main/community/reply/v1.pb.dart'
    show ReplyInfo, DetailListReply;
import 'package:piliplusplus/grpc/reply.dart';
import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/models/common/reply/reply_sort_type.dart';
import 'package:piliplusplus/models_new/dynamic/dyn_mention/item.dart';
import 'package:piliplusplus/pages/common/publish/publish_route.dart';
import 'package:piliplusplus/pages/common/reply/fold/reply_fold_mixin.dart';
import 'package:piliplusplus/pages/common/reply/reply_controller.dart';
import 'package:piliplusplus/pages/video/reply_new/view.dart';
import 'package:piliplusplus/pages/video/reply_reply/tree.dart';
import 'package:piliplusplus/utils/id_utils.dart';
import 'package:piliplusplus/utils/storage_pref.dart';
import 'package:extended_nested_scroll_view/extended_nested_scroll_view.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

/// 楼中楼“加载全部回复”的分页重试退避策略（纯函数，便于单测）。
///
/// 失败后按 300ms → 1s → 3s → 5s 递增等待，最多自动重排 [maxAttempts] 次；
/// 超过上限由调用方停止并提示，绝不再回到每 300ms 一次的重试风暴。
class ReplyRetryPolicy {
  const ReplyRetryPolicy._();

  /// 首轮成功后的下一轮间隔（保持原有 300ms 的连续翻页节奏）。
  static const Duration stepDelay = Duration(milliseconds: 300);

  /// 连续失败最多自动重排的次数。
  static const int maxAttempts = 4;

  static const List<Duration> _backoff = [
    Duration(milliseconds: 300),
    Duration(seconds: 1),
    Duration(seconds: 3),
    Duration(seconds: 5),
  ];

  /// `failedAttempts` 为已连续失败的次数（从 1 开始）；超出上限返回 null 表示放弃重试。
  static Duration? delayForFailure(int failedAttempts) {
    if (failedAttempts < 1 || failedAttempts > maxAttempts) return null;
    return _backoff[failedAttempts - 1];
  }
}

class VideoReplyReplyController extends ReplyController
    with
        GetSingleTickerProviderStateMixin,
        ReplyLocateMixin,
        BaseReplyFoldMixin {
  VideoReplyReplyController({
    required this.hasRoot,
    required this.id,
    required this.oid,
    required this.rpid,
    required this.dialog,
    required this.replyType,
  });
  final int? dialog;
  int? id;
  // 视频aid 请求时使用的oid
  @override
  int oid;
  // rpid 请求楼中楼回复
  int rpid;
  @override
  int replyType;

  bool hasRoot = false;
  final firstFloor = Rxn<ReplyInfo>();

  final index = RxnInt();

  final listController = ListController();

  late final horizontalPreview = Pref.horizontalPreview;

  @override
  dynamic get sourceId => replyType == 1 ? IdUtils.av2bv(oid) : oid;

  @override
  ReplySortType get prefSortType => Pref.reply2SortType;

  late final removedReply = HashMap<Int64, ReplyInfo>();

  @override
  void onInit() {
    super.onInit();
    queryData();
  }

  @override
  List<ReplyInfo>? getDataList(response) {
    return dialog != null ? response.replies : response.root.replies;
  }

  @override
  bool customHandleResponse(bool isRefresh, Success response) {
    final data = response.response;

    if (isRefresh) {
      handleSubjectControl(data.subjectControl);
    }

    // reply2Reply // isDialogue.not
    if (data is DetailListReply) {
      count.value = data.root.count.toInt();
      if (isRefresh && !hasRoot) {
        firstFloor.value ??= data.root;
      }
      if (id != null) {
        setIndexById(Int64(id!), data.root.replies);
        id = null;
      }

      getFoldCard(data.mixedCards);
    }

    handlePagination(
      cursor: data.cursor,
      offset: data.paginationReply.nextOffset,
    );

    return false;
  }

  Iterable<ReplyInfo> getParentChain(int index, ReplyInfo? firstFloor) {
    final data = loadingState.value.dataOrNull;
    if (data == null) return const [];
    final item = data[index];
    final replies = [item];
    for (var i = index - 1, parent = item.parent; i >= 0; i--) {
      final item = data[i];
      if (item.id == parent) {
        replies.add(item);
        parent = item.parent;
      }
    }
    if (firstFloor != null && firstFloor.id != replies.last.id) {
      replies.add(firstFloor);
    }
    return replies.reversed;
  }

  bool setIndexById(Int64 id64, [List<ReplyInfo>? replies]) {
    final index = (replies ?? loadingState.value.dataOrNull ?? const [])
        .indexWhere((item) => item.id == id64);
    if (index != -1) {
      this.index.value = index;
      jumpToItem(index);
      return true;
    }
    return false;
  }

  ExtendedNestedScrollController? nestedController;

  @pragma('vm:notify-debugger-on-exception')
  void jumpToItem(int index) {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      colorAnimController.forward(from: 0);
      try {
        // ignore: invalid_use_of_visible_for_testing_member
        final offset = listController.getOffsetToReveal(index, 0.25);
        if (offset.isFinite) {
          if (nestedController case final nestedController?) {
            nestedController.nestedPositions.last.localJumpTo(offset);
          } else {
            scrollController.jumpTo(offset);
          }
        }
      } catch (_) {}
    });
  }

  @override
  Future<LoadingState> customGetData() => dialog != null
      ? ReplyGrpc.dialogList(
          type: replyType,
          oid: oid,
          root: rpid,
          dialog: dialog!,
          offset: nextOffset,
        )
      : ReplyGrpc.detailList(
          type: replyType,
          oid: oid,
          root: rpid,
          rpid: id ?? 0,
          mode: mode,
          offset: nextOffset,
          removed: removedReply,
        );

  @override
  Future<void> onReload() {
    if (loadingState.value.isSuccess) {
      index.value = null;
    }
    return super.onReload();
  }

  Future<ReplyInfo?> _sendReply(ReplyInfo replyItem) async {
    final (bool inputDisable, String? hint) = replyHint;
    if (inputDisable) return null;

    final oid = replyItem.oid.toInt();
    final root = replyItem.id.toInt();
    final key = oid + root;

    final replyInfo = await Get.key.currentState!.push(
      PublishRoute<ReplyInfo>(
        pageBuilder: (context, _, _) {
          return ReplyPage(
            hint: hint,
            oid: oid,
            root: root,
            parent: root,
            replyType: replyType,
            replyItem: replyItem,
            items: savedReplies[key],
            onSave: (reply) {
              if (reply.isEmpty) {
                savedReplies.remove(key);
              } else {
                savedReplies[key] = reply.toList();
              }
            },
          );
        },
      ),
    );

    if (replyInfo != null) {
      savedReplies.remove(key);
      count.value += 1;
      if (enableCommAntifraud) {
        onCheckReply(replyInfo, isManual: false);
      }
    }
    return replyInfo;
  }

  @override
  Future<void> onReply(
    covariant ReplyInfo replyItem, {
    int? oid,
    int? replyType,
    covariant int index = -1,
    MentionItem? mentionItem,
  }) async {
    assert(index != -1 || replyItem.root == replyItem.id);

    if (await _sendReply(replyItem) case final replyInfo?) {
      loadingState
        ..value.dataOrNull?.insert(index + 1, replyInfo)
        ..refresh();
    }
  }

  Timer? _replyTimer;
  Future<void>? _inflightReply;
  final progress = RxDouble(0);

  /// 连续失败次数：成功一轮后清零，超过 [ReplyRetryPolicy.maxAttempts] 即停止自动重排。
  int _replyRetryCount = 0;

  /// 重排代际：`onRefresh`/`onClose` 自增一次，旧 fetch 回来后不再排下一轮（可取消）。
  int _replyCancelGen = 0;

  /// 在飞 fetch 的序号，避免旧 fetch 的 `finally` 清掉新 fetch 的句柄。
  int _replyFetchSeq = 0;

  bool get inFetchReply => _replyTimer != null || _inflightReply != null;

  void _cancelReplyTimer() {
    _replyTimer?.cancel();
    _replyTimer = null;
  }

  /// 用户入口（“加载全部回复”按钮）：重置失败计数后重新开始一轮。
  void nextReplyRound() {
    _cancelReplyTimer();
    _replyRetryCount = 0;
    _startReplyRound();
  }

  Future<void> _startReplyRound() {
    _replyTimer = null;
    final seq = ++_replyFetchSeq;
    final future = _fetchNextReply(_replyCancelGen, seq);
    _inflightReply = future;
    return future;
  }

  void _createReplyTimer(Duration delay) {
    _replyTimer = Timer(delay, _startReplyRound);
  }

  Future<void> _fetchNextReply(int cancelGen, int seq) async {
    // 只有“已到末页且还有折页”这一轮才是取折页，其余都是普通翻页。
    final folding = isEnd && foldCard != null;
    final before = loadingState.rawValue.dataOrNull?.length ?? 0;
    try {
      if (folding) {
        await loadFoldList(toast: false);
      } else {
        await queryData(false);
      }
    } finally {
      if (seq == _replyFetchSeq) _inflightReply = null;
    }
    // 已被 onRefresh/onClose 取消，或控制器已销毁：不得再排任何一轮。
    if (isClosed || cancelGen != _replyCancelGen) return;
    if (isEnd && foldCard == null) {
      buildTree();
      return;
    }
    // 失败判定：取折页没取完，或本页既没追加条目也没把 isEnd 置位。
    final failed = folding
        ? foldCard != null
        : (!isEnd && (loadingState.rawValue.dataOrNull?.length ?? 0) <= before);
    if (!failed) {
      _replyRetryCount = 0;
      _createReplyTimer(ReplyRetryPolicy.stepDelay);
      return;
    }
    if (ReplyRetryPolicy.delayForFailure(++_replyRetryCount) case final delay?) {
      _createReplyTimer(delay);
    } else {
      // 达到上限：停止重排并告知用户，保留已加载的回复。
      SmartDialog.showToast('加载回复失败，请稍后重试');
    }
  }

  @override
  Future<void> queryData([bool isRefresh = true]) async {
    await super.queryData(isRefresh);
    if (isEnd) {
      progress.value = 1;
    } else if (count.rawValue > 0) {
      progress.value =
          (loadingState.rawValue.dataOrNull?.length ?? 0) / count.rawValue;
    }
  }

  @override
  Future<void> onLoadMore() {
    if (_replyTimer != null) {
      assert(_inflightReply == null);
      _cancelReplyTimer();
      return _startReplyRound();
    } else if (_inflightReply case final future?) {
      return future;
    }
    return super.onLoadMore();
  }

  @override
  void queryBySort() {
    if (replyTree.rawValue != null) return;
    super.queryBySort();
  }

  @override
  Future<void> onRefresh() async {
    if (replyTree.rawValue != null) return;
    // 取消自动重排：停 timer + 自增代际，让在飞的那一轮回来后不再排下一轮。
    _cancelReplyTimer();
    _replyCancelGen++;
    _replyRetryCount = 0;
    // 再等它在飞的那一轮落地。`loadFoldList` 走 grpc，没有基类的代际判断，
    // 它晚于刷新结果返回就会把旧折页 addAll 进刷新后的新列表并污染 count；
    // 这里把折页 append 串行化到整表替换之前（代际已自增，不会续排）。
    if (_inflightReply case final inflight?) await inflight;
    return super.onRefresh();
  }

  @override
  void onClose() {
    _cancelReplyTimer();
    _replyCancelGen++;
    super.onClose();
  }

  bool showReplyTree = false;
  final replyTree = Rxn<ReplyTree>();

  void buildTree() {
    final data = loadingState.rawValue.dataOrNull;
    if (data == null || data.isEmpty) return;
    final seen = HashSet<Int64>();
    data.retainWhere((i) => seen.add(i.id));
    showReplyTree = true;
    replyTree.value = ReplyTree.build(
      data: data,
      seen: seen,
      rootId: firstFloor.rawValue?.id ?? data.first.root,
      removed: removedReply,
      foldDepth: Pref.foldDepth,
    );
  }

  void toggleCollapseTree(int index) {
    replyTree
      ..rawValue!.toggleCollapse(index)
      ..refresh();
  }

  bool setIndexByTreeNode(int end, ReplyTreeNode? node) {
    if (node != null) {
      final index = replyTree.rawValue!.reverseIdentityIndexOf(node, end);
      if (index != -1) {
        this.index.value = index;
        jumpToItem(index);
        return true;
      }
    }
    return false;
  }

  Future<void> onReplyByTreeNode(int index, ReplyInfo replyItem) async {
    if (await _sendReply(replyItem) case final replyInfo?) {
      replyTree
        ..rawValue!.appendLeaf(replyInfo, index)
        ..refresh();

      final data = loadingState.rawValue.dataOrNull;
      if (data != null) {
        final index = data.reverseIdentityIndexOf(replyItem);
        data.insert(index + 1, replyInfo);
      }
    }
  }

  void onRemoveByTreeNode(int index, ReplyInfo replyItem) {
    replyTree
      ..rawValue!.remove(index)
      ..refresh();

    final data = loadingState.rawValue.dataOrNull;
    if (data != null) {
      final index = data.reverseIdentityIndexOf(replyItem);
      onRemove(index, replyItem, null);
    }
  }
}
