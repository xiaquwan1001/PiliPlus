part of 'package:piliplusplus/pages/live_room/controller.dart';

mixin _LiveDMStreamMixin
    on
        GetxController,
        _LiveDMTrimMixin,
        _LiveSCMixin,
        _LiveDMMixin,
        _LiveBlockMixin {
  LiveMessageStream? _msgStream;
  LiveMessageStream? get msgStream => _msgStream;

  /// 拉取弹幕凭证的出口；测试注入以便不触网地驱动认证失败重取。
  @visibleForTesting
  Future<LoadingState<LiveDmInfoData>> Function({required Object roomId})
      dmTokenFetcher = LiveHttp.liveRoomGetDanmakuToken;

  /// 弹出用户提示的出口；测试注入以便断言文案与行为一致。
  @visibleForTesting
  void Function(String message) dmToast = SmartDialog.showToast;

  /// 认证失败后最多主动重取一次的预算（每次 [startLiveMsgStream] 重置）。
  /// 无上限会变成「token 失效 → 重取 → 新 token 也失效」的重取风暴。
  int _dmTokenRefetchBudget = 1;

  late final headerKey = GlobalKey<TimeBatteryMixin>();
  late final RxString title = ''.obs;
  late final RxnString onlineCount = RxnString();
  late final RxnString watchedShow = RxnString();
  Widget get watchedWidget => Obx(() {
    if (watchedShow.value case final watchedShow?) {
      return Text(
        watchedShow,
        style: const TextStyle(
          fontSize: 12,
          color: Colors.white,
        ),
      );
    }
    return const SizedBox.shrink();
  });

  void startLiveMsgStream() {
    _dmTokenRefetchBudget = 1;
    if (messages.isEmpty) {
      prefetchDM();
      if (showSuperChat) getSuperChatMsg();
    }
    if (_msgStream != null) {
      return;
    }
    if (dmInfo != null) {
      initDm(dmInfo!);
      return;
    }
    _fetchDmToken();
  }

  Future<void> _fetchDmToken() async {
    final res = await dmTokenFetcher(roomId: roomId);
    if (res case Success(:final response)) {
      initDm(dmInfo = response);
    }
  }

  Future<void> initDm(LiveDmInfoData info) async {
    if (info.hostList.isEmpty) return;
    final stream = LiveMessageStream(
      streamToken: info.token,
      roomId: roomId,
      uid: Accounts.heartbeat.mid,
      servers: info.hostList
          .map((host) => 'wss://${host.host}:${host.wssPort}/sub')
          .toList(),
      // 认证失败/放弃重连的提示都走页面的统一出口（B1-12）：测试能断言，
      // 生产也不会绕过 `SmartDialog` 的皮肤与去重。
      toast: dmToast,
    )..addEventListener(_danmakuListener);
    stream.onAuthFailed = (_) => _onDmAuthFailed(stream);
    stream.onTerminated = () => _onDmTerminated(stream);
    _msgStream = stream;
    stream.init();
  }

  /// 重连达上限：流对象已通过自己注入的出口提示过用户，这里只把死对象作废。
  ///
  /// 旧实现只置流内部的 `_active=false`，[_msgStream] 仍非空 ⇒ 之后的
  /// `startLiveMsgStream`（暂停恢复、二级页返回、生命周期事件）全被
  /// `_msgStream != null` 挡住，再也不会重建（F1-07）。
  void _onDmTerminated(LiveMessageStream stream) {
    if (!identical(_msgStream, stream)) return;
    _msgStream = null;
  }

  /// token 失效：[dmInfo] 里的旧凭证不能再拿来重建，否则暂停/恢复、二级页返回
  /// 都会拿同一个死 token 再换回一条认证失败。缓存和流对象一起作废，
  /// 并**立即**主动重取一次——认证失败不改变播放器状态，不主动重取的话
  /// 弹幕会一直死到下一次生命周期事件，而提示文案说的是「正在重新获取」。
  void _onDmAuthFailed(LiveMessageStream stream) {
    if (!identical(_msgStream, stream)) return;
    dmInfo = null;
    _msgStream = null;
    _refetchDmToken();
  }

  Future<void> _refetchDmToken() async {
    // 新一轮已在位（用户切后台/返回二级页触发过 startLiveMsgStream）：不重复拉。
    if (isClosed || _msgStream != null) return;
    if (_dmTokenRefetchBudget <= 0) {
      dmToast('弹幕凭证重新获取失败，请重新进入直播间');
      return;
    }
    _dmTokenRefetchBudget--;
    dmToast('正在重新获取弹幕凭证');
    final LoadingState<LiveDmInfoData> res;
    try {
      res = await dmTokenFetcher(roomId: roomId);
    } catch (_) {
      // 重取本身可能抛网络异常：这是事件回调，不能把异常留给 zone。
      if (!isClosed) dmToast('弹幕凭证重新获取失败，请重新进入直播间');
      return;
    }
    if (isClosed || _msgStream != null) return;
    if (res case Success(:final response)) {
      initDm(dmInfo = response);
    } else {
      dmToast('弹幕凭证重新获取失败，请重新进入直播间');
    }
  }

  void addDm(dynamic msg, [DanmakuContentItem<DanmakuExtra>? item]) {
    _trimDm();

    if (plPlayerController.showDanmaku) {
      if (item != null && plPlayerController.enableShowLiveDanmaku.value) {
        danmakuController?.addDanmaku(item);
      }
      if (autoScroll && !disableAutoScroll.value) {
        messages.add(msg);
        scrollToBottom();
        return;
      }
    }

    messages.addOnly(msg);
  }

  @pragma('vm:notify-debugger-on-exception')
  void _danmakuListener(dynamic obj) {
    try {
      // logger.i(' 原始弹幕消息 ======> ${jsonEncode(obj)}');
      switch (obj['cmd']) {
        case 'DANMU_MSG':
          final info = obj['info'];
          final first = info[0];
          final content = first[15];
          final user = content['user'];
          // final midHash = first[7];
          final uid = user['uid'] as int;
          final msg = info[1];
          if (isBlocked(msg, uid)) {
            return;
          }
          final Map<String, dynamic> extra = jsonDecode(content['extra']);
          final name = user['base']['name'];
          BaseEmote? uemote;
          if (first[13] case Map<String, dynamic> map) {
            uemote = BaseEmote.fromJson(map);
          }
          final checkInfo = info[9];
          final liveExtra = LiveDanmaku(
            id: extra['id_str'],
            mid: uid,
            dmType: extra['dm_type'],
            ts: checkInfo['ts'],
            ct: checkInfo['ct'],
          );
          Owner? reply;
          final replyMid = extra['reply_mid'];
          if (replyMid != null && replyMid != 0) {
            reply = Owner(
              mid: replyMid,
              name: extra['reply_uname'],
            );
          }
          addDm(
            DanmakuMsg(
              name: name,
              text: msg,
              emots: (extra['emots'] as Map<String, dynamic>?)?.map(
                (k, v) => MapEntry(k, BaseEmote.fromJson(v)),
              ),
              uemote: uemote,
              extra: liveExtra,
              reply: reply,
              medalInfo: GlobalData().showMedal
                  ? UinfoMedal.lightMedal(user['medal'])
                  : null,
            ),
            DanmakuContentItem(
              msg,
              color: DanmakuOptions.blockColorful
                  ? Colors.white
                  : DmUtils.decimalToColor(extra['color']),
              type: DmUtils.getPosition(extra['mode']),
              // extra['send_from_me'] is invalid
              selfSend: isMainLogin && uid == mid,
              extra: liveExtra,
            ),
          );
          break;
        case 'SUPER_CHAT_MESSAGE' when showSuperChat:
          final item = SuperChatItem.fromJson(obj['data'], roomId);
          superChatMsg.insert(0, item);
          addDm(item);
          if (!enableFSSC) return;
          if (Platform.isAndroid && AndroidHelper.isPipMode) return;
          if (plPlayerController.showDanmaku &&
              (isFullScreen || plPlayerController.isDesktopPip)) {
            fsSC.value = item.copyWith(
              endTime: math.min(
                item.endTime,
                DateTime.now().millisecondsSinceEpoch ~/ 1000 + 10,
              ),
            );
          }
          break;
        // case 'SUPER_CHAT_MESSAGE_DELETE' when showSuperChat:
        //   if (obj['roomid'] == roomId) {
        //     final ids = obj['data']?['ids'] as List?;
        //     if (ids != null && ids.isNotEmpty) {
        //       if (superChatType == .valid) {
        //         superChatMsg.removeWhere((e) => ids.contains(e.id));
        //       } else {
        //         bool? refresh;
        //         for (final id in ids) {
        //           if (superChatMsg.firstWhereOrNull((e) => e.id == id)
        //               case final item?) {
        //             item.deleted = true;
        //             refresh ??= true;
        //           }
        //         }
        //         if (refresh ?? false) {
        //           superChatMsg.refresh();
        //         }
        //       }
        //     }
        //   }
        case 'WATCHED_CHANGE':
          watchedShow.value = obj['data']['text_large'];
          break;
        case 'ONLINE_RANK_COUNT':
          onlineCount.value = NumUtils.numFormat(obj['data']['count']);
          break;
        case 'ROOM_CHANGE':
          title.value = obj['data']['title'];
          break;
        case 'MESSAGEBOX_USER_MEDAL_CHANGE':
          if (kDebugMode) {
            debugPrint(Utils.jsonEncoder.convert(obj));
          }
          if (isMainLogin) {
            final json = obj['data']['uinfo_medal'];
            final updateRuid = json['ruid'];
            final medalRuid = medal.rawValue?.ruid;
            if (medalRuid == updateRuid ||
                (medalRuid == null && updateRuid == ruid)) {
              medal.value = .fromJson(json);
            }
          }
          break;
      }
    } catch (e, s) {
      if (kDebugMode) {
        Utils.reportError(e, s);
      }
    }
  }

  void stopLiveMsgStream() {
    _msgStream?.close();
    _msgStream = null;
  }
}

/// 播放器回到播放态时是否该恢复弹幕：页面不可见时交给生命周期/路由回调，
/// 播放器事件不得在后台重新拉起连接。
bool shouldStartDm({required PlayerStatus status, required bool pageVisible}) =>
    pageVisible && status.isPlaying;

/// 播放器事件是否该关掉弹幕长连接。
///
/// 只看「用户明确暂停」（`PlPlayerController.userPaused`，唯一来源是
/// `PauseIntent`），不看 `status.isPlaying`：Android 缓存耗尽时 mpv 会发
/// `playing=false`，那不是用户意图，据此 `stopService()` 会连带关 WS + 停
/// 计时器（F1-08）。页面不可见时同样返回 false —— 后台
/// `stopService(stopDM: false)` 的「保留弹幕」意图不能被播放器事件抵消。
bool shouldStopDm({
  required PlayerStatus status,
  required bool userPaused,
  required bool pageVisible,
}) => pageVisible && !status.isPlaying && userPaused;
