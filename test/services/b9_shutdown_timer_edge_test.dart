// B2-18（定时关闭三个子项）的边界用例。
//
// 三条判别力要点（对应的阴性对照见 REPORT-L-misc）：
// 1. 未播放时到点**不能静默**：要有可见提示，且状态收尾（计时器/deadline 一起清）；
// 2. `_waitUntilCompleted` 是**媒体级**开关：换了视频就作废，不许把上一个视频的
//    选择带到下一段（否则下一个视频播完 App 自己退出）；
// 3. 到点统一 `_stopTimer()` 收尾：`_durationInMinutes=0` 时不许留下已到点的 deadline。

import 'package:piliplusplus/services/shutdown_timer_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late int exitCalls;
  late int pauseCalls;
  late Object media;
  late List<String> toasts;

  setUp(() {
    exitCalls = 0;
    pauseCalls = 0;
    media = 'aid1-cid1';
    toasts = <String>[];
    shutdownTimerService
      ..reset()
      ..onExit = (() => exitCalls++)
      ..onPause = (() => pauseCalls++)
      ..toast = toasts.add
      ..mediaKey = (() => media)
      ..isPlaying = (() => false);
  });

  tearDown(() {
    shutdownTimerService
      ..reset()
      ..onExit = null
      ..onPause = null
      ..toast = null
      ..mediaKey = null
      ..isPlaying = null;
  });

  group('子项 1：未播放时到点不静默', () {
    test('暂停型到点：给可见提示，且不做无意义的 pause 调用', () {
      shutdownTimerService.debugSchedule(
        durationInMinutes: 30,
        exit: false,
        isPlaying: false,
        fireImmediately: true,
      );
      expect(toasts, isNotEmpty, reason: '没在播放也必须让人知道到点了');
      expect(toasts.last, contains('定时'));
      expect(pauseCalls, 0);
      expect(exitCalls, 0);
    });

    test('暂停型到点且正在播放：调用 pause 并提示已暂停', () {
      // debugSchedule 会把 onPause 直接赋成它的参数（同时作用域里的 onPause），
      // 所以这里必须显式传入，否则 setUp 里的回调会被 null 覆盖。
      shutdownTimerService.debugSchedule(
        durationInMinutes: 30,
        exit: false,
        isPlaying: true,
        onPause: () => pauseCalls++,
        fireImmediately: true,
      );
      expect(pauseCalls, 1);
      expect(toasts.last, contains('暂停'));
    });
  });

  group('子项 2：到点必须收尾（计时器 + deadline）', () {
    test('暂停型到点后 isActive=false 且 deadline=null', () {
      shutdownTimerService.debugSchedule(
        durationInMinutes: 30,
        exit: false,
        isPlaying: false,
        fireImmediately: true,
      );
      expect(shutdownTimerService.isActive, isFalse);
      expect(
        shutdownTimerService.deadline,
        isNull,
        reason: '只清计时器不清 deadline ⇒ 倒计时 UI 与 isActive 永久对不上',
      );
    });

    test('退出型到点后同样收尾，且真的走 onExit', () {
      shutdownTimerService.debugSchedule(
        durationInMinutes: 30,
        exit: true,
        isPlaying: false,
        fireImmediately: true,
      );
      expect(exitCalls, 1);
      expect(shutdownTimerService.isActive, isFalse);
      expect(shutdownTimerService.deadline, isNull);
    });
  });

  group('子项 3：等待态与 waitUntilCompleted 绑定媒体', () {
    test('在媒体 A 上置 waitUntilCompleted，到点会进入等待态', () {
      shutdownTimerService.debugSchedule(
        durationInMinutes: 30,
        exit: true,
        waitUntilCompleted: true,
        isPlaying: true,
        fireImmediately: true,
      );
      expect(shutdownTimerService.isWaiting, isTrue);
      expect(exitCalls, 0);
    });

    test('换到媒体 B 后，A 的 waitUntilCompleted 不再生效（直接退出）', () {
      shutdownTimerService.debugSchedule(
        durationInMinutes: 30,
        exit: true,
        waitUntilCompleted: true,
        isPlaying: true,
        fireImmediately: false,
      );
      // 用户在到点前换了视频（cid 变了）。
      media = 'aid2-cid2';
      shutdownTimerService.debugHandleShutdown();
      expect(shutdownTimerService.isWaiting, isFalse, reason: '等待态只对设置它的媒体有效');
      expect(exitCalls, 1, reason: '开关已随媒体失效 ⇒ 到点就该退出，而不是等下一段播完');
    });

    test('媒体没变时等待态仍生效（正对照，防止上一条变成「永远不等待」）', () {
      shutdownTimerService.debugSchedule(
        durationInMinutes: 30,
        exit: true,
        waitUntilCompleted: true,
        isPlaying: true,
        fireImmediately: false,
      );
      shutdownTimerService.debugHandleShutdown();
      expect(shutdownTimerService.isWaiting, isTrue);
      expect(exitCalls, 0);
    });

    test('等待态过期后 handleWaiting 返回 false 且不退出', () {
      shutdownTimerService.debugSchedule(
        durationInMinutes: 30,
        exit: true,
        waitUntilCompleted: true,
        isPlaying: true,
        fireImmediately: true,
      );
      expect(shutdownTimerService.isWaiting, isTrue);
      media = 'aid9-cid9';
      expect(shutdownTimerService.handleWaiting(), isFalse);
      expect(exitCalls, 0);
    });
  });
}
