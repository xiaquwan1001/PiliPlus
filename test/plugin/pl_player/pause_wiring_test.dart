import 'dart:async';
import 'dart:io';

import 'package:piliplusplus/plugin/pl_player/controller.dart';
import 'package:piliplusplus/plugin/pl_player/utils/pause_intent.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// P2-2a / B2-01：缓冲期暂停的**接线**行为测试。
///
/// 旧测试只对 `controller.dart` 做源码切片（`pause_entry_source_test.dart`），
/// 或把 `shouldHaltExistingPlayer` 在测试里复刻一遍（`pause_intent_test.dart`
/// 的恒真断言）。这里驱动真实入口 [PlPlayerController.pauseIfExists] 与
/// `pause()` 里的 `_pauseIntent` 记账点，用注入的 fake 播放器（
/// [PlPlayerController.debugPausePlayer]）断言：
/// - 缓冲期（`playerStatus == .paused`，mpv 发过 `playing=false`）也真的调用
///   播放器 `pause()`，不再在 `isPlaying` 前置里早退；
/// - `_pauseIntent.onPause(source)` 早于对播放器 `pause()` 的 await。
void main() {
  late Directory tempDir;
  late PlPlayerController controller;

  setUpAll(() async {
    // 控制器的字段初始化读 Pref（Hive 设置箱），不需要 libmpv / media_kit；
    // 播放器暂停由 [PlPlayerController.debugPausePlayer] 注入的 fake 承接。
    tempDir = await Directory.systemTemp.createTemp('piliplus-pause-wiring-');
    Hive.init(tempDir.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.video = await Hive.openBox('video');
    GStorage.localCache = await Hive.openBox('localCache');
    controller = PlPlayerController.getInstance();
  });

  setUp(() {
    // 用例间复位用户意图（上一例的 userPaused 会跨例残留）。
    controller.debugPauseIntent.onPlay();
  });

  tearDownAll(() async {
    PlPlayerController.debugPausePlayer = null;
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  test('缓冲期通知栏暂停（user）：真暂停，且记账早于 await 播放器', () async {
    // mpv 进入 paused-for-cache：`stream.playing=false` ⇒ playerStatus = .paused
    controller.playerStatus = .paused;
    expect(controller.playerStatus.isPlaying, isFalse, reason: '前提：缓冲期');

    final playerPause = Completer<void>();
    var pauseCalls = 0;
    bool? userPausedWhenPlayerPaused;
    PlPlayerController.debugPausePlayer = () {
      pauseCalls++;
      userPausedWhenPlayerPaused = controller.userPaused;
      return playerPause.future;
    };

    final future = PlPlayerController.pauseIfExists(source: PauseSource.user);

    // pause() 是 async，但 body 会同步执行到第一个 await：调用返回时
    // 播放器 pause 已下发、意图已记账 —— 这正是「记账早于 await」的可观测证据。
    expect(pauseCalls, 1, reason: '缓冲期也必须真的调用播放器 pause()，不得早退');
    expect(
      userPausedWhenPlayerPaused,
      isTrue,
      reason: '用户意图必须先于 await 播放器记账（mpv 抛错/拖住也不能丢）',
    );
    expect(controller.userPaused, isTrue);
    expect(future, isNotNull);

    playerPause.complete();
    await future;
    expect(controller.playerStatus.isPlaying, isFalse);
  });

  test('缓冲期拔耳机（system）：真暂停，但不污染用户意图', () async {
    controller.playerStatus = .paused;

    final playerPause = Completer<void>();
    var pauseCalls = 0;
    bool? userPausedWhenPlayerPaused;
    PlPlayerController.debugPausePlayer = () {
      pauseCalls++;
      userPausedWhenPlayerPaused = controller.userPaused;
      return playerPause.future;
    };

    // becomingNoisy 回调：`PlPlayerController.pauseIfExists()`，默认 system
    final future = PlPlayerController.pauseIfExists();

    expect(pauseCalls, 1, reason: '拔耳机也必须真的调用播放器 pause()');
    expect(
      userPausedWhenPlayerPaused,
      isFalse,
      reason: '拔耳机是系统事件，记成用户暂停会让看门狗整段跳过计数',
    );
    expect(controller.userPaused, isFalse);
    expect(future, isNotNull);

    playerPause.complete();
    await future;
  });

  test('非缓冲期（正在播放）通知栏暂停：同样真暂停并记账', () async {
    // 阳性对照：修复前后都应通过，确保上面的断言不是靠「永远暂停」取胜。
    controller.playerStatus = .playing;

    final playerPause = Completer<void>();
    var pauseCalls = 0;
    bool? userPausedWhenPlayerPaused;
    PlPlayerController.debugPausePlayer = () {
      pauseCalls++;
      userPausedWhenPlayerPaused = controller.userPaused;
      return playerPause.future;
    };

    final future = PlPlayerController.pauseIfExists(source: PauseSource.user);

    expect(pauseCalls, 1);
    expect(userPausedWhenPlayerPaused, isTrue);
    playerPause.complete();
    await future;
  });
}
