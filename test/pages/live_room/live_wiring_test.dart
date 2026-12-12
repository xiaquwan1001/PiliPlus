import 'dart:io';

import 'package:piliplusplus/pages/live_room/controller.dart';
import 'package:piliplusplus/plugin/pl_player/controller.dart';
import 'package:piliplusplus/models/common/video/base_quality.dart';
import 'package:piliplusplus/plugin/pl_player/models/data_source.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';

/// P2-2c：F1-01/F1-03 的**接线**测试。
///
/// Batch4 复核指出这两条只有「纯函数/闸类单测 + grep 源码子串」，
/// 接线本身（构造时注入、onClose 复原/关闸）没有被执行过。这里改为
/// 构造**真实** [LiveRoomController] 并走真实 `onInit`/`onClose` 路径：
/// 只把两个取流入口（`queryLiveUrl`/`queryLiveInfoH5`）换成 fake，
/// 避免触网与 libmpv；`_refetchLiveSource`、`onClose` 里的复原/关闸逻辑
/// 全是生产代码。
class _RecordingLiveRoomController extends LiveRoomController {
  _RecordingLiveRoomController(super.heroTag);

  int queryCalls = 0;
  final List<bool> initPlayerFlags = [];

  /// fake 取流结果：新的签名地址（旧地址带 expires=1 即死链接）。
  String? nextUrl;

  @override
  Future<bool> queryLiveUrl({
    bool autoFullScreenFlag = false,
    bool initPlayer = true,
    LiveQuality? qn,
  }) async {
    queryCalls += 1;
    initPlayerFlags.add(initPlayer);
    if (nextUrl case final url?) {
      videoUrl = url;
      return true;
    }
    return false;
  }

  @override
  Future<void> queryLiveInfoH5() async {}
}

void main() {
  late Directory tempDir;
  late PlPlayerController player;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-live-wiring-');
    Hive.init(tempDir.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.video = await Hive.openBox('video');
    GStorage.localCache = await Hive.openBox('localCache');
    Get.testMode = true;
  });

  tearDownAll(() async {
    await Hive.close();
    await Directory(tempDir.path).delete(recursive: true);
  });

  setUp(() {
    Get.routing.update((routing) => routing.args = 12345);
    // 共享单例是本文件的跨用例状态，先回到「没有回调的干净点播态」。
    player = PlPlayerController.getInstance()
      ..resetToVodSource()
      ..refetchDataSource = null;
  });

  Future<DataSource> Function() fakePrev() => () async => throw StateError('prev');

  test('构造即注入：早于 onInit 的第一次取流，且确是本房间的重取回调', 
      () async {
    final prev = fakePrev();
    player.refetchDataSource = prev;

    final controller = _RecordingLiveRoomController('wiring-install');
    addTearDown(() {
      if (!controller.isClosed) Get.delete<LiveRoomController>(tag: 'install');
    });

    final installed = player.refetchDataSource;
    expect(installed, isNotNull);
    expect(installed, isNot(prev), reason: '直播间必须覆盖掉上一个页面（视频页）的回调');

    // 真实生命周期：Get.put 触发 onInit 的第一次取流，不得把回调改回去
    // （注入发生在构造体，早于 onInit）
    Get.put<LiveRoomController>(controller, tag: 'install');
    await pumpEventQueue();
    expect(
      player.refetchDataSource,
      installed,
      reason: '注入必须早于 onInit；onInit 之后再注入会给视频页回调留窗口期',
    );
    expect(controller.queryCalls, 1);
    expect(controller.initPlayerFlags.last, isTrue, reason: 'onInit 的首次取流要真的开播');

    // 回调内容确实是本房间的「重新取流」：刷新地址但 initPlayer:false
    controller.nextUrl = 'https://live.example.com/room.m3u8?expires=2';
    final source = await installed!();
    expect(controller.queryCalls, 2);
    expect(
      controller.initPlayerFlags.last,
      isFalse,
      reason: '重取只刷新地址，重开由 refetchAndPlay 做（否则同一地址连开两次）',
    );
    expect(source.videoSource, contains('expires=2'));
  });

  test('onClose：复原上一个回调、关闸、共享单例回到点播态（真实路径）', () async {
    final prev = fakePrev();
    player.refetchDataSource = prev;

    final controller = _RecordingLiveRoomController('wiring-close');
    Get.put<LiveRoomController>(controller, tag: 'close');
    await pumpEventQueue();
    expect(player.isLive, isTrue);

    // 在飞的一轮取流（进入直播间后开闸）
    final inFlight = controller.liveUrlGeneration.next();
    expect(controller.liveUrlGeneration.isStale(inFlight), isFalse);
    final liveRefetch = player.refetchDataSource!;

    // 真实关页路径：Get.delete → _onDelete（置 isClosed）→ onClose
    Get.delete<LiveRoomController>(tag: 'close');

    expect(player.refetchDataSource, prev, reason: '退出直播间必须还回视频页的回调');
    expect(
      controller.liveUrlGeneration.isStale(inFlight),
      isTrue,
      reason: 'onClose 必须关闸，迟到的取流响应不得再落地',
    );
    expect(player.isLive, isFalse, reason: '共享单例退出直播间后必须回到点播语义');

    // 关页后即便有残留闭包拿着回调，也不得把本房间的流交给单例播放器
    controller.nextUrl = 'https://live.example.com/room.m3u8?expires=9';
    await expectLater(liveRefetch(), throwsStateError);
  });

  test('onClose 只复原自己装过的回调，不剥掉后来者的注入', () async {
    final prev = fakePrev();
    player.refetchDataSource = prev;

    final controller = _RecordingLiveRoomController('wiring-restore');
    Get.put<LiveRoomController>(controller, tag: 'restore');
    await pumpEventQueue();

    final other = fakePrev();
    player.refetchDataSource = other; // 另一个页面后来居上

    Get.delete<LiveRoomController>(tag: 'restore');
    expect(
      player.refetchDataSource,
      other,
      reason: '按 == 复原：别把后来者注入的回调覆盖成更早的那个',
    );
  });
}
