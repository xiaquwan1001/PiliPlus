import 'dart:async';
import 'dart:io';

import 'package:piliplusplus/models/common/video/base_quality.dart';
import 'package:piliplusplus/pages/live_room/controller.dart';
import 'package:piliplusplus/plugin/pl_player/models/play_status.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';

/// 只替换取流出口的直播间控制器：`changeQn` 的回滚/重试逻辑全是生产代码。
class _FakeFetchLiveRoomController extends LiveRoomController {
  _FakeFetchLiveRoomController(super.heroTag);

  /// 本次取流是否成功
  bool succeed = false;

  /// 挂住下一次取流（模拟在飞请求），`changeQn` 的重叠/迟到情形用
  Completer<bool>? gate;

  /// 每次真正发出的请求（清晰度）
  final List<LiveQuality> requests = [];

  @override
  Future<bool> queryLiveUrl({
    bool autoFullScreenFlag = false,
    bool initPlayer = true,
    LiveQuality? qn,
  }) async {
    requests.add(qn ?? currentQn.value!);
    if (gate case final pending?) {
      gate = null;
      return pending.future;
    }
    return succeed;
  }

  @override
  Future<void> queryLiveInfoH5() async {}
}

/// F1-08 / F1-15：直播页「弹幕连接该不该停」与「切清晰度失败的回滚」。
///
/// F1-08：`view.playerListener` 旧实现拿 `status.isPlaying == false` 当用户暂停
/// ⇒ Android 缓存耗尽（mpv 发 `playing=false`）会关 WS + 停计时器；后台
/// `stopService(stopDM: false)` 的「保留弹幕」意图也被随后的播放器事件抵消。
/// 现在判据抽成 `shouldStartDm`/`shouldStopDm`，用户意图只认
/// `PlPlayerController.userPaused`（`PauseIntent` 的唯一来源）。
///
/// F1-15：`changeQn` 旧实现先写 `currentQn` 再取流，失败不回滚 ⇒ 菜单高亮与
/// 实际在播的流不一致，且同一档再点被 `currentQn == qn` 的早退吞掉、无法重试。
///
/// 阴性对照见 REPORT-L-tcp-live.md：把 `shouldStopDm` 的 `userPaused` 改回
/// `!status.isPlaying`、把 `changeQn` 的回滚那两行删掉，对应用例必红。
void main() {
  group('F1-08 弹幕连接的停止/恢复判据', () {
    test('播放中且页面可见 ⇒ 恢复、不停', () {
      const status = PlayerStatus.playing;
      expect(shouldStartDm(status: status, pageVisible: true), isTrue);
      expect(
        shouldStopDm(status: status, userPaused: false, pageVisible: true),
        isFalse,
      );
      expect(
        shouldStopDm(status: status, userPaused: true, pageVisible: true),
        isFalse,
        reason: '实时流在放时用户意图不成立（暂停会先改变 status）',
      );
    });

    test('缓存暂停（playing=false 但非用户暂停）⇒ 既不停也不重建连接', () {
      const status = PlayerStatus.paused;
      expect(
        shouldStopDm(status: status, userPaused: false, pageVisible: true),
        isFalse,
        reason: '旧实现按 !isPlaying 停掉 WS + 计时器（F1-08）',
      );
      expect(shouldStartDm(status: status, pageVisible: true), isFalse);
    });

    test('用户明确暂停 ⇒ 停弹幕连接', () {
      expect(
        shouldStopDm(
          status: PlayerStatus.paused,
          userPaused: true,
          pageVisible: true,
        ),
        isTrue,
      );
      expect(
        shouldStopDm(
          status: PlayerStatus.completed,
          userPaused: true,
          pageVisible: true,
        ),
        isTrue,
      );
    });

    test('页面不可见 ⇒ 播放器事件一律不参与（后台保留弹幕的意图优先）', () {
      expect(
        shouldStartDm(status: PlayerStatus.playing, pageVisible: false),
        isFalse,
        reason: '后台不得被播放器事件重新拉起连接',
      );
      expect(
        shouldStopDm(
          status: PlayerStatus.paused,
          userPaused: true,
          pageVisible: false,
        ),
        isFalse,
        reason: 'didChangeAppLifecycleState(stopDM:false) 的意图不能被抵消',
      );
    });

    test('接线：playerListener 用两个判据，且不再有「else 无条件 stopService」', () {
      final source = File('lib/pages/live_room/view.dart').readAsStringSync();
      final start = source.indexOf(
        'void playerListener(PlayerStatus status) {',
      );
      expect(start, isNonNegative, reason: 'view.dart 里找不到 playerListener');
      final end = source.indexOf('  @override\n  void dispose() {', start);
      expect(end, greaterThan(start));
      final listener = source.substring(start, end);

      expect(listener, contains('shouldStartDm('));
      expect(listener, contains('shouldStopDm('));
      expect(
        listener,
        contains('userPaused: plPlayerController.userPaused'),
        reason: '用户意图只能来自 PauseIntent，不能拿 playing 反推',
      );
      expect(
        listener,
        contains('pageVisible: plPlayerController.visible'),
      );
      // 旧形状：`if (isPlaying) {...} else { ..pause()..stopService() }`
      expect(
        RegExp(
          r'\}\s*else\s*\{\s*liveController\s*\.\.danmakuController\?\.pause\(\)\s*\.\.stopService\(\)',
        ).hasMatch(listener),
        isFalse,
        reason: '任何「else 就停」的写法都会把缓存暂停当成用户暂停（F1-08）',
      );
    });
  });

  group('F1-15 切清晰度失败回滚', () {
    late Directory tempDir;

    setUpAll(() async {
      tempDir = await Directory.systemTemp.createTemp('piliplus-live-qn-');
      Hive.init(tempDir.path);
      GStorage.setting = await Hive.openBox('setting');
      GStorage.video = await Hive.openBox('video');
      GStorage.localCache = await Hive.openBox('localCache');
    });

    tearDownAll(() async {
      await Hive.close();
      await Directory(tempDir.path).delete(recursive: true);
    });

    setUp(() => Get.testMode = true);

    test('resolveQnAfterSwitch：成功停在目标档，失败回到切换前的档', () {
      expect(
        resolveQnAfterSwitch(
          previous: LiveQuality.origin,
          requested: LiveQuality.bluRay,
          success: true,
        ),
        LiveQuality.bluRay,
      );
      expect(
        resolveQnAfterSwitch(
          previous: LiveQuality.origin,
          requested: LiveQuality.bluRay,
          success: false,
        ),
        LiveQuality.origin,
        reason: '失败后菜单高亮必须回滚到实际在播的档',
      );
      expect(
        resolveQnAfterSwitch(
          previous: null,
          requested: LiveQuality.bluRay,
          success: false,
        ),
        isNull,
        reason: '还没有实际在播的档时回滚成「未确定」，不要谎报目标档',
      );
    });

    test('失败 ⇒ 高亮回滚且同一档可以再点一次真的重试', () async {
      Get.routing.update((routing) => routing.args = 12345);
      final controller = _FakeFetchLiveRoomController('qn-rollback');
      // 不调 onClose：`scrollController` 等 late 字段只在 onInit 里初始化
      addTearDown(() => controller.plPlayerController.refetchDataSource = null);
      controller.currentQn.value = LiveQuality.origin;

      controller.succeed = false;
      expect(await controller.changeQn(LiveQuality.bluRay), isFalse);
      expect(
        controller.currentQn.value,
        LiveQuality.origin,
        reason: '旧实现把高亮留在失败的目标档，与实际在播的流不一致',
      );
      expect(controller.requests, [LiveQuality.bluRay]);

      // 同一档再点：旧实现在 `currentQn == qn` 处早退，请求根本发不出去
      controller.succeed = true;
      expect(await controller.changeQn(LiveQuality.bluRay), isTrue);
      expect(
        controller.requests,
        [LiveQuality.bluRay, LiveQuality.bluRay],
        reason: '回滚之后同一档必须能重试',
      );
      expect(controller.currentQn.value, LiveQuality.bluRay);
    });

    test('切换成功但服务端仍报原档 ⇒ 高亮以服务端为准（不强留目标档）', () async {
      Get.routing.update((routing) => routing.args = 12345);
      final controller = _FakeFetchLiveRoomController('qn-server-wins');
      // 不调 onClose：`scrollController` 等 late 字段只在 onInit 里初始化
      addTearDown(() => controller.plPlayerController.refetchDataSource = null);
      controller.currentQn.value = LiveQuality.origin;

      controller.succeed = true;
      await controller.changeQn(LiveQuality.bluRay);
      // 生产里 `initLiveUrl` 会在成功分支用 `item.currentQn` 覆盖；这里断言
      // 「早退条件只认同一个档」，避免把「服务端没给这一档」误判成已切换。
      expect(await controller.changeQn(LiveQuality.bluRay), isTrue);
      expect(controller.requests, hasLength(1), reason: '同一档不重复取流');
    });

    test('先点 B 再点 C：B 的迟到失败不得把高亮回滚成 B 之前的 A', () async {
      Get.routing.update((routing) => routing.args = 12345);
      final controller = _FakeFetchLiveRoomController('qn-double-tap');
      addTearDown(() => controller.plPlayerController.refetchDataSource = null);
      controller.currentQn.value = LiveQuality.origin;

      // 第一次点击（B=bluRay）的请求在飞
      final inFlightFirst = Completer<bool>();
      controller.gate = inFlightFirst;
      final first = controller.changeQn(LiveQuality.bluRay);
      await pumpEventQueue();
      expect(controller.currentQn.value, LiveQuality.bluRay);

      // 用户又点了 C=superHD，C 成功落地
      controller.succeed = true;
      final second = controller.changeQn(LiveQuality.superHD);
      await pumpEventQueue();
      expect(controller.currentQn.value, LiveQuality.superHD);

      // B 的请求迟到且失败（代际已作废）：回滚不是「B 切换失败」，
      // 不能把高亮写回 A，更不能盖掉 C
      inFlightFirst.complete(false);
      expect(await first, isFalse);
      await second;
      expect(
        controller.currentQn.value,
        LiveQuality.superHD,
        reason: '被代际作废的旧切换回滚会把后点的档盖掉（F1-15 复发）',
      );
    });

    test('取流被别的刷新代际作废 ⇒ 迟到回滚不得抹掉服务端刚写的档', () async {
      Get.routing.update((routing) => routing.args = 12345);
      final controller = _FakeFetchLiveRoomController('qn-stale-refetch');
      addTearDown(() => controller.plPlayerController.refetchDataSource = null);
      controller.currentQn.value = LiveQuality.origin;

      final inFlight = Completer<bool>();
      controller.gate = inFlight;
      final switching = controller.changeQn(LiveQuality.bluRay);
      await pumpEventQueue();

      // 下拉刷新 / `_refetchLiveSource` 成功后 `initLiveUrl` 写服务端实际档位
      controller.currentQn.value = LiveQuality.super2K;

      inFlight.complete(false);
      expect(await switching, isFalse);
      expect(
        controller.currentQn.value,
        LiveQuality.super2K,
        reason: '高亮以服务端为准，迟到回滚不得擦掉 item.currentQn',
      );
    });
  });
}
