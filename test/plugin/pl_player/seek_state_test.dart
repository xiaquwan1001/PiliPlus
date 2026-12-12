import 'dart:io';

import 'package:piliplusplus/models_new/video/video_detail/data.dart';
import 'package:piliplusplus/models_new/video/video_detail/page.dart';
import 'package:piliplusplus/plugin/pl_player/models/play_status.dart';
import 'package:piliplusplus/services/audio_handler.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// B2-08：视频页 `seekTo` 成功之后没有把新位置推进
/// `videoPlayerServiceHandler`（旧代码只有 `_updateIOSPip`），
/// 通知栏/锁屏的 `updatePosition` 与「快进 10s」的基准停在 seek 前的值。
///
/// 两段证据：
/// - 生产接线（控制器需要 libmpv，只能用源码钉住）：`seekTo` 在 `await seek`
///   之后、`catch` 之前调 `_updatePlaybackState(position: position)`；
/// - 通知栏语义（真实 [VideoPlayerServiceHandler]）：`onUpdateState(position:)`
///   就是把位置写进 `playbackState.updatePosition` 的那一步 —— 控制器不调它，
///   锁屏进度就不可能跟着 seek 走。
void main() {
  late Directory tempDir;

  setUpAll(() async {
    // VideoPlayerServiceHandler 的字段初始化读 Pref（Hive 设置箱）。
    tempDir = await Directory.systemTemp.createTemp('piliplus-seek-state-');
    Hive.init(tempDir.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.video = await Hive.openBox('video');
    GStorage.localCache = await Hive.openBox('localCache');
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  group('seekTo 接线（源码契约）', () {
    final source = File(
      'lib/plugin/pl_player/controller.dart',
    ).readAsStringSync();

    String seekBody() {
      final start = source.indexOf('Future<void> seekTo(Duration position)');
      expect(start, isNonNegative, reason: 'controller.dart 里找不到 seekTo');
      final end = source.indexOf('/// 设置倍速', start);
      expect(end, greaterThan(start), reason: 'seekTo 之后找不到 setPlaybackSpeed');
      return source.substring(start, end);
    }

    test('seek 成功后推 _updatePlaybackState(position: position)', () {
      final body = seekBody();
      final seekAt = body.indexOf('await ctr.seek(position)');
      final updateAt = body.indexOf('_updatePlaybackState(position: position)');
      final catchAt = body.indexOf('catch (e)');

      expect(seekAt, isNonNegative);
      expect(
        updateAt,
        greaterThan(seekAt),
        reason: 'seek 之后必须把新位置推进状态流/通知栏（B2-08）',
      );
      expect(
        updateAt,
        lessThan(catchAt),
        reason: '状态更新必须在 try 的成功路径里，不能落在 catch',
      );
      expect(
        body,
        isNot(contains('_updateIOSPip(position)')),
        reason: 'PiP 位置更新由 _updatePlaybackState 内部完成，不要另起一条路径',
      );
    });

    test('没有播放器时 seekTo 是空操作（不引入 null 崩溃）', () {
      expect(seekBody(), contains('if (ctr == null) return;'));
    });
  });

  test('通知栏/锁屏的 updatePosition 跟着 onUpdateState(position:) 走', () {
    final handler = VideoPlayerServiceHandler()
      ..enableBackgroundPlay = true
      ..onVideoDetailChange(
        VideoDetailData(
          title: 'seek-state',
          duration: 600,
          pages: [Part(cid: 1, part: 'P1', duration: 600)],
        ),
        1,
        'hero',
      );

    void notify(Duration position) => handler.onUpdateState(
      PlayerStatus.playing,
      false,
      false,
      position: position,
      speed: 1,
    );

    notify(const Duration(seconds: 10));
    expect(
      handler.playbackState.value.updatePosition,
      const Duration(seconds: 10),
    );

    // seek 到的位置必须能覆盖旧值：这就是 seekTo 里补的那次调用所做的事。
    notify(const Duration(seconds: 95));
    expect(
      handler.playbackState.value.updatePosition,
      const Duration(seconds: 95),
      reason: '不调 _updatePlaybackState(position:) 时这里会停在 seek 前的值',
    );
  });
}
