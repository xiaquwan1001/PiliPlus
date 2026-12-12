import 'dart:io';

import 'package:piliplusplus/plugin/pl_player/controller.dart';
import 'package:piliplusplus/plugin/pl_player/utils/player_error_policy.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// REVIEW-FIX §4.1：`isLive` 是共享单例上的可变标志，离开直播间后不复位，
/// 「视频页→直播间→返回视频页」的窗口期内点播 403 恢复会走直播分支
/// （只重开同一失效地址）。
///
/// 这里驱动生产代码本身：真实的 [PlPlayerController] 单例 +
/// [recoveryPathFor]（`refetchAndPlay` 选路用的就是它），不在测试里重写判断。
/// `LiveRoomController` 起不来（`roomId = Get.arguments` 需要真实路由），
/// 所以「onClose 真的调了复位」用源码接线断言钉住；阴性对照见 FIX-LIVE.md。
void main() {
  late Directory tempDir;

  setUpAll(() async {
    // 控制器的字段初始化读 Pref（Hive 设置箱），不需要 libmpv / media_kit。
    tempDir = await Directory.systemTemp.createTemp('piliplus-live-flag-');
    Hive.init(tempDir.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.video = await Hive.openBox('video');
    GStorage.localCache = await Hive.openBox('localCache');
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  test('直播间退出后共享实例复位：点播 403 恢复回到页面 refetch', () {
    final player = PlPlayerController.getInstance(isLive: true);
    expect(player.isLive, isTrue);
    // 直播间自己也注入了 refetch 回调（重新 queryLiveUrl）：选路只看「有没有
    // 回调」，直播地址会过期，重开同一地址救不回来（F1-01）。视频页回调的
    // 劫持面由「直播间构造时覆盖回调、onClose 复原」兜住（见
    // `test/pages/live_room/live_refetch_test.dart`），不再由选路兜。
    expect(
      recoveryPathFor(isLive: player.isLive, hasRefetchDataSource: true),
      RecoveryPath.refetchFromPage,
    );

    // LiveRoomController.onClose 调用的就是这个 API
    player.resetToVodSource();

    expect(player.isLive, isFalse);
    // 复位后同一格（点播 + 有 refetch 回调）必须回到页面 refetch
    expect(
      recoveryPathFor(isLive: player.isLive, hasRefetchDataSource: true),
      RecoveryPath.refetchFromPage,
    );
  });

  test('点播页面用默认参数取实例，不得改写直播标记', () {
    final live = PlPlayerController.getInstance(isLive: true);
    expect(live.isLive, isTrue);

    // 视频页 controller 的写法：getInstance()（默认 isLive: false）
    final vod = PlPlayerController.getInstance();
    expect(identical(vod, live), isTrue);
    expect(
      vod.isLive,
      isTrue,
      reason: '复位只能由 resetToVodSource 显式触发，取实例不能顺手改标记',
    );
  });

  test('LiveRoomController.onClose 真的调了复位（控制器不可实例化，只钉接线）', () {
    final source = File('lib/pages/live_room/controller.dart').readAsStringSync();
    final start = source.indexOf('void onClose()');
    expect(start, isNonNegative, reason: '直播页 controller 的 onClose 不见了');
    final end = source.indexOf('super.onClose();', start);
    expect(end, greaterThan(start));
    expect(source.substring(start, end), contains('resetToVodSource()'));
  });
}
