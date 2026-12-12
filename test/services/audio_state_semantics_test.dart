import 'dart:io';

import 'package:piliplusplus/models_new/video/video_detail/page.dart';
import 'package:piliplusplus/plugin/pl_player/models/play_status.dart';
import 'package:piliplusplus/services/audio_handler.dart';
import 'package:piliplusplus/services/audio_session.dart';
import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// 通知栏播放状态机（B2-09 / B2-16 / B2-10 / B2-19）与音频会话生命周期
/// （B2-17）。
///
/// `BaseAudioHandler` 是纯 Dart（rxdart BehaviorSubject），所以 handler 本体
/// 可以离线实例化：`enableBackgroundPlay` 现在是惰性读 Pref 的 getter，测试用
/// setter 注入、不碰 Hive。需要平台通道的部分（真实 `AudioSession`）用注入的
/// 失败工厂 + 源码断言钉住。
void main() {
  VideoPlayerServiceHandler newHandler({bool backgroundPlay = true}) {
    return VideoPlayerServiceHandler()
      ..enableBackgroundPlay = true
      ..clear() // 重置静态 _item / 去重状态
      ..enableBackgroundPlay = backgroundPlay;
  }

  Part part({int cid = 1, String title = 'p1'}) =>
      Part(cid: cid, part: title, duration: 30);

  group('B2-09 playbackState 语义', () {
    test('paused ⇒ playing == false（不再用缓冲态反推播放态）', () {
      final handler = newHandler()
        ..onVideoDetailChange(part(), 1, 'heroA')
        ..onUpdateState(
          PlayerStatus.paused,
          false,
          false,
          position: const Duration(seconds: 3),
          speed: 1,
        );
      expect(handler.playbackState.value.playing, isFalse);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.ready,
      );
    });

    test('paused + buffering + 播放意图仍在放 ⇒ playing == true（P2-1）', () {
      final handler = newHandler()
        ..isPlaying = (() => true)
        ..onVideoDetailChange(part(), 1, 'heroA')
        ..onUpdateState(
          PlayerStatus.paused,
          true,
          false,
          position: const Duration(seconds: 3),
          speed: 1,
        );
      expect(
        handler.playbackState.value.playing,
        isTrue,
        reason: 'mpv paused-for-cache 不是用户暂停：卡顿时不能掉前台服务/换成播放按钮',
      );
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.buffering,
      );
    });

    test('paused + buffering + 用户真暂停 ⇒ playing == false（P2-1）', () {
      final handler = newHandler()
        ..isPlaying = (() => false)
        ..onVideoDetailChange(part(), 1, 'heroA')
        ..onUpdateState(
          PlayerStatus.paused,
          true,
          false,
          position: const Duration(seconds: 3),
          speed: 1,
        );
      expect(handler.playbackState.value.playing, isFalse);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.buffering,
      );
    });

    test('playing / completed 的映射与缓冲态一致', () {
      final handler = newHandler()
        ..onVideoDetailChange(part(), 1, 'heroA')
        ..onUpdateState(
          PlayerStatus.playing,
          true,
          false,
          position: const Duration(seconds: 1),
          speed: 1,
        );
      expect(handler.playbackState.value.playing, isTrue);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.buffering,
      );
      handler.onUpdateState(
        PlayerStatus.playing,
        false,
        false,
        position: const Duration(seconds: 2),
        speed: 1,
      );
      expect(handler.playbackState.value.playing, isTrue);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.ready,
      );
      handler.onUpdateState(
        PlayerStatus.completed,
        false,
        false,
        position: const Duration(seconds: 30),
        speed: 1,
      );
      expect(handler.playbackState.value.playing, isFalse);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.completed,
      );
    });

    test('纯映射函数独立可测（不经 handler）', () {
      // 无播放意图注入 ⇒ 回落旧行为（playing 等于缓冲态）。
      expect(
        playbackStateForStatus(PlayerStatus.paused, true),
        (playing: true, processingState: AudioProcessingState.buffering),
      );
      expect(
        playbackStateForStatus(PlayerStatus.paused, true, playIntent: true),
        (playing: true, processingState: AudioProcessingState.buffering),
      );
      expect(
        playbackStateForStatus(PlayerStatus.paused, true, playIntent: false),
        (playing: false, processingState: AudioProcessingState.buffering),
      );
      // 不缓冲的 paused 一律 playing == false（用户真暂停 / 音频页路径）。
      expect(
        playbackStateForStatus(PlayerStatus.paused, false),
        (playing: false, processingState: AudioProcessingState.ready),
      );
      expect(
        playbackStateForStatus(PlayerStatus.paused, false, playIntent: true),
        (playing: false, processingState: AudioProcessingState.ready),
      );
      expect(
        playbackStateForStatus(PlayerStatus.playing, false),
        (playing: true, processingState: AudioProcessingState.ready),
      );
      expect(
        playbackStateForStatus(PlayerStatus.completed, true),
        (playing: false, processingState: AudioProcessingState.completed),
      );
    });

    test('onUpdateState 走纯映射，旧写法（playing = isBuffering）不再存在', () {
      final source = File('lib/services/audio_handler.dart').readAsStringSync();
      expect(source, contains('playbackStateForStatus('));
      expect(source, isNot(contains('playing = isBuffering')));
    });
  });

  group('B2-16 进度去重', () {
    test('同配置同秒去重，但不同秒/不同配置照常推送', () async {
      final handler = newHandler()..onVideoDetailChange(part(), 1, 'heroA');
      var emissions = 0;
      final sub = handler.playbackState.listen((_) => emissions++);
      await Future<void>.delayed(Duration.zero);
      emissions = 0; // 丢掉 BehaviorSubject 的 seed 值

      handler.onUpdateState(
        PlayerStatus.playing,
        false,
        false,
        position: const Duration(seconds: 5),
        speed: 1,
      );
      await Future<void>.delayed(Duration.zero);
      expect(emissions, 1, reason: '_lastPos 现在真的会被赋值，进度首次推送');

      handler.onUpdateState(
        PlayerStatus.playing,
        false,
        false,
        position: const Duration(seconds: 5),
        speed: 1,
      );
      await Future<void>.delayed(Duration.zero);
      expect(emissions, 1, reason: '同一秒的重复推送被去重');

      handler.onUpdateState(
        PlayerStatus.playing,
        false,
        false,
        position: const Duration(seconds: 6),
        speed: 1,
      );
      await Future<void>.delayed(Duration.zero);
      expect(emissions, 2, reason: '进度变化不能被去重吞掉（B2-16 的原缺陷）');

      handler.onUpdateState(
        PlayerStatus.playing,
        true,
        false,
        position: const Duration(seconds: 6),
        speed: 1,
      );
      await Future<void>.delayed(Duration.zero);
      expect(emissions, 3, reason: '缓冲态变化属于新配置');
      await sub.cancel();
    });
  });

  group('B2-10 清理不受后台播放开关守卫', () {
    test('运行期关开关后 clear() 仍然清掉通知栏', () {
      final handler = newHandler()..onVideoDetailChange(part(), 1, 'heroA');
      expect(handler.mediaItem.value, isNotNull);

      handler
        ..enableBackgroundPlay = false // 运行期关开关
        ..clear();
      expect(handler.mediaItem.value, isNull);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.idle,
      );
    });

    test('clear() 里没有 enableBackgroundPlay 守卫（源码级）', () {
      final source = File('lib/services/audio_handler.dart').readAsStringSync();
      final start = source.indexOf('void clear() {');
      expect(start, isNonNegative);
      final body = source.substring(start, source.indexOf('\n  }', start));
      expect(body, isNot(contains('enableBackgroundPlay')));
      expect(body, contains('mediaItem.add(null)'));
    });
  });

  group('B2-19 视频页退出后通知栏清空', () {
    test('运行期关开关后 onVideoDetailDispose 仍然清空（B2-19 + B2-10）', () {
      final handler = VideoPlayerServiceHandler()
        ..enableBackgroundPlay = true
        ..clear()
        ..onVideoDetailChange(part(), 1, 'heroA');
      expect(handler.mediaItem.value, isNotNull);

      handler
        ..enableBackgroundPlay = false // 运行期关开关
        ..onVideoDetailDispose('heroA');
      expect(handler.mediaItem.value, isNull);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.idle,
      );
    });

    test('onVideoDetailDispose 清空最后一支时真的 clear()', () {
      final handler = newHandler()..onVideoDetailChange(part(), 1, 'heroA');
      expect(handler.mediaItem.value, isNotNull);

      handler.onVideoDetailDispose('heroA');
      expect(handler.mediaItem.value, isNull);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.idle,
      );
    });

    test('还有别的 item 时只回退到最后一个，不清空', () {
      final handler = newHandler()
        ..onVideoDetailChange(part(cid: 1, title: 'a'), 1, 'heroA')
        ..onVideoDetailChange(part(cid: 2, title: 'b'), 2, 'heroB')
        ..onVideoDetailDispose('heroB');
      expect(handler.mediaItem.value?.id, '1heroA');
    });
  });

  group('B2-17 音频会话生命周期', () {
    test('初始化失败不抛，setActive 安全返回 false，dispose 幂等', () async {
      final handler = AudioSessionHandler(
        sessionFactory: () async => throw StateError('no platform channel'),
      );
      await handler.initSession();
      expect(await handler.setActive(true), isFalse);
      await handler.dispose();
      await handler.dispose();
    });

    test('无 late 字段、订阅被保存并可取消、初始化只建一次', () {
      final source = File('lib/services/audio_session.dart').readAsStringSync();
      expect(source, isNot(contains('late AudioSession _session')));
      expect(source, contains('StreamSubscription<AudioInterruptionEvent>?'));
      expect(source, contains('StreamSubscription<void>?'));
      expect(source, contains('_initFuture ??='));
      expect(source, contains('await _interruptionSub?.cancel()'));
      expect(source, contains('await _noisySub?.cancel()'));
      expect(source, contains('_initFuture = null'), reason: 'dispose 后允许重新初始化');
    });

    test('setupServiceLocator 幂等（只建一套 handler/监听）', () {
      final source = File('lib/services/service_locator.dart').readAsStringSync();
      expect(source, contains('_setupFuture ??= _setup()'));
    });
  });
}
