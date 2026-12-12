// 定时关闭服务

import 'dart:async' show Timer;

import 'package:piliplusplus/models/common/enum_with_label.dart';
import 'package:piliplusplus/pages/video/introduction/ugc/widgets/menu_row.dart';
import 'package:piliplusplus/plugin/pl_player/controller.dart';
import 'package:piliplusplus/utils/device_utils.dart';
import 'package:piliplusplus/utils/duration_utils.dart';
import 'package:piliplusplus/utils/page_utils.dart';
import 'package:piliplusplus/utils/theme_utils.dart';
import 'package:collection/collection.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPicker;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get_rx/src/rx_types/rx_types.dart';
import 'package:get/get_state_manager/src/rx_flutter/rx_obx_widget.dart';
import 'package:material_ui/material_ui.dart';

const _kSqueeze = 1.25;
const _kItemExtent = 38.0;

enum _ShutdownType with EnumWithLabel {
  pause('暂停视频'),
  exit('退出APP');

  @override
  final String label;
  const _ShutdownType(this.label);
}

final shutdownTimerService = ShutdownTimerService._internal();

class ShutdownTimerService {
  ShutdownTimerService._internal();

  VoidCallback? onPause;
  ValueGetter<bool>? isPlaying;

  DateTime? _deadline;
  DateTime? get deadline => _deadline;
  Timer? _shutdownTimer;
  bool get isActive => _shutdownTimer?.isActive ?? false;
  int _durationInMinutes = 0;
  _ShutdownType _shutdownType = .pause;

  /// 到点后是否在等「当前视频播完」。等待态绑定到当时的媒体身份：
  /// 换了视频 / 页面（cid 变了）就自动失效，不会让下一个视频播完时退出 App。
  bool _waiting = false;
  Object? _waitingMedia;

  /// 媒体身份解析：默认取当前播放器的 cid；单测可替换。
  /// 只有等待态用它判归属，定时器本身与页面无关。
  Object? Function()? mediaKey;

  bool get isWaiting =>
      _waiting &&
      (_waitingMedia == null || _waitingMedia == _currentMediaKey());

  /// 「额外等待视频播放完毕」是**媒体级**开关：只有在设置它的那个媒体上仍然有效。
  /// 谁置谁清——换媒体（或页面换了 cid）就自动作废，不会把上一个视频的选择
  /// 带到下一段播放里（B2-18 子项 3）。
  bool _waitUntilCompleted = false;
  Object? _waitUntilCompletedMedia;

  bool get _waitUntilCompletedActive =>
      _waitUntilCompleted && _waitUntilCompletedMedia == _currentMediaKey();

  void _setWaitUntilCompleted(bool value) {
    _waitUntilCompleted = value;
    _waitUntilCompletedMedia = value ? _currentMediaKey() : null;
  }

  /// 退出动作（单测可替换，避免在测试进程里直接 exit）。
  VoidCallback? onExit;

  /// 可见提示（单测可替换，避免依赖 SmartDialog）。
  void Function(String message)? toast;

  void _showToast(String message) => (toast ?? SmartDialog.showToast)(message);

  Object? _currentMediaKey() {
    final resolve = mediaKey;
    return resolve != null ? resolve() : PlPlayerController.instance?.cid;
  }

  void _clearWaiting() {
    _waiting = false;
    _waitingMedia = null;
  }

  /// 进入等待态：计时已到点，只剩「等当前视频播完」。
  /// 一并清 deadline，免得倒计时 UI 与全局状态还抱着一个已到点的 deadline。
  void _enterWaiting() {
    _waiting = true;
    _waitingMedia = _currentMediaKey();
    _durationInMinutes = 0;
    _deadline = null;
    _stopTimer();
  }

  /// 播放器 / 页面离开了当前媒体：只清属于它的等待态，
  /// **不动**定时器与 deadline —— 定时关闭是全局设置，进一次音频页不该把它取消。
  void onMediaDetached() {
    if (!_waiting) return;
    if (_waitingMedia == null || _waitingMedia == _currentMediaKey()) {
      _clearWaiting();
    }
  }

  /// 收尾：计时器与 deadline 一起清。deadline 必须无条件清 —— 只清计时器会留下
  /// 一个已到点的 deadline，倒计时 UI 与 `isActive` 就永久对不上（B2-18 子项 2）。
  void _stopTimer() {
    _shutdownTimer?.cancel();
    _shutdownTimer = null;
    _deadline = null;
  }

  void reset([int durationInMinutes = 0]) {
    _stopTimer();
    _clearWaiting();
    _durationInMinutes = durationInMinutes;
  }

  void _startShutdownTimer(int durationInMinutes) {
    reset(durationInMinutes);
    if (durationInMinutes == 0) {
      _showToast('取消定时关闭');
      return;
    }
    _showToast('设置 ${_format(durationInMinutes)} 后定时关闭');
    _deadline = DateTime.now().add(Duration(minutes: durationInMinutes));
    _shutdownTimer = Timer(
      Duration(minutes: durationInMinutes),
      _handleShutdown,
    );
  }

  void _handleShutdown() {
    switch (_shutdownType) {
      case .pause:
        late final player = PlPlayerController.instance;
        final isPlaying =
            this.isPlaying?.call() ?? player?.playerStatus.isPlaying ?? false;
        if (isPlaying && _waitUntilCompletedActive) {
          _enterWaiting();
          return;
        }
        // 到点一律先收尾：无论是暂停还是「本来就没在播」，都不能留下
        // 已到点的 deadline / 还活着的计时器（B2-18 子项 2）。
        _durationInMinutes = 0;
        _stopTimer();
        if (isPlaying) {
          (onPause ?? player?.pause)?.call();
          _showToast('定时时间已到，已暂停');
        } else {
          // 没在播放时也要给可见反馈，不能静默过期（B2-18 子项 1）。
          _showToast('定时时间已到');
        }
      case .exit:
        if (_waitUntilCompletedActive) {
          final isPlaying =
              this.isPlaying?.call() ??
              PlPlayerController.instance?.playerStatus.isPlaying ??
              false;
          if (isPlaying) {
            _enterWaiting();
            return;
          }
        }
        _durationInMinutes = 0;
        _stopTimer();
        _syncProgressAndExit();
    }
  }

  /// 当前媒体的播放结束：只消费归属这个媒体的等待态。
  /// 等待态已过期（媒体换了 / 页面走了）就顺手清掉并返回 false，
  /// 不再执行暂停或退出 —— 否则下一个视频刚播完 App 就自己退出（B2-03）。
  bool handleWaiting() {
    if (!isWaiting) {
      _clearWaiting();
      return false;
    }
    final type = _shutdownType;
    _clearWaiting();
    switch (type) {
      case .pause:
        _durationInMinutes = 0;
        _stopTimer();
        _showToast('定时时间已到，已暂停');
      case .exit:
        _syncProgressAndExit();
    }
    return true;
  }

  void _syncProgressAndExit() {
    if (PlPlayerController.instance case final player?) {
      final res = player.makeHeartBeat(
        player.position.value,
        type: .completed,
        isManual: true,
      );
      if (res != null) {
        res.whenComplete(onExit ?? DeviceUtils.exitApp);
        return;
      }
    }
    (onExit ?? DeviceUtils.exitApp)();
  }

  /// 单测入口：按面板同样的参数布置一次定时，不做 UI / toast（[fireImmediately]
  /// 直接走一次到点处理，不依赖真实计时器）。
  @visibleForTesting
  void debugSchedule({
    required int durationInMinutes,
    required bool exit,
    bool waitUntilCompleted = false,
    bool isPlaying = false,
    bool fireImmediately = false,
    VoidCallback? onPause,
  }) {
    reset();
    _durationInMinutes = durationInMinutes;
    _shutdownType = exit ? _ShutdownType.exit : _ShutdownType.pause;
    _setWaitUntilCompleted(waitUntilCompleted);
    this.isPlaying = () => isPlaying;
    this.onPause = onPause;
    _deadline = DateTime.now().add(Duration(minutes: durationInMinutes));
    if (fireImmediately) {
      _handleShutdown();
    } else {
      _shutdownTimer = Timer(
        Duration(minutes: durationInMinutes),
        _handleShutdown,
      );
    }
  }

  /// 单测入口：直接走一次到点处理，让用例可以在 [debugSchedule] 与到点之间
  /// 插入「换媒体 / 播放状态变化」。
  @visibleForTesting
  void debugHandleShutdown() => _handleShutdown();

  static (int hour, int minute) _parseMinutes(int minutes) =>
      (minutes ~/ 60, minutes % 60);

  static String _format(int minutes) {
    if (minutes == 60) return '60分钟';
    final (int hour, int minute) = _parseMinutes(minutes);
    if (hour > 0 && minute > 0) {
      return '$hour小时$minute分钟';
    } else if (hour > 0) {
      return '$hour小时';
    } else {
      return '$minute分钟';
    }
  }

  Widget _pickerBuider(
    int count, {
    required ValueChanged<int> onSelectedItemChanged,
    required FixedExtentScrollController scrollController,
  }) {
    return CupertinoPicker(
      // looping: true,
      squeeze: _kSqueeze,
      itemExtent: _kItemExtent,
      scrollController: scrollController,
      onSelectedItemChanged: onSelectedItemChanged,
      children: List.generate(
        count,
        (index) => Center(
          child: Text(
            index.toString().padLeft(2, '0'),
            style: const TextStyle(fontSize: 20, letterSpacing: .4),
          ),
        ),
      ),
    );
  }

  void _showTimePickerDialog(
    BuildContext context,
    VoidCallback onCountdown,
    StateSetter setState,
  ) {
    final values = _parseMinutes(_durationInMinutes);
    var hour = values.$1;
    var minute = values.$2;

    final hourController = FixedExtentScrollController(initialItem: hour);
    final minuteController = FixedExtentScrollController(initialItem: minute);

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        contentPadding: const .fromLTRB(20, 6, 20, 0),
        actionsPadding: const .fromLTRB(20, 0, 20, 16),
        constraints: const .tightFor(width: 320, height: 320),
        content: Row(
          children: [
            Expanded(
              child: _pickerBuider(
                25,
                scrollController: hourController,
                onSelectedItemChanged: (value) => hour = value,
              ),
            ),
            const Text('时'),
            const SizedBox(width: 10),
            Expanded(
              child: _pickerBuider(
                60,
                scrollController: minuteController,
                onSelectedItemChanged: (value) => minute = value,
              ),
            ),
            const Text('分'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(
              '取消',
              style: TextStyle(color: ColorScheme.of(context).outline),
            ),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              _startShutdownTimer(hour * 60 + minute);
              onCountdown();
              setState(() {});
            },
            child: const Text('确认'),
          ),
        ],
      ),
    ).whenComplete(() {
      hourController.dispose();
      minuteController.dispose();
    });
  }

  void showScheduleExitDialog(
    BuildContext context, {
    required bool isFullScreen,
    bool isLive = false,
  }) {
    const Set<int> scheduleTimeMinutes = {0, 15, 30, 45, 60};
    const TextStyle titleStyle = TextStyle(fontSize: 14);
    if (isLive) {
      _setWaitUntilCompleted(false);
    }

    final child = ShutdownPanel(
      builder: (context, countdown, onCountdown, setState) {
        final theme = Theme.of(context);
        return Padding(
          padding: const .all(12),
          child: Material(
            clipBehavior: .hardEdge,
            color: theme.colorScheme.surface,
            borderRadius: const .all(.circular(12)),
            child: ListView(
              padding: const .symmetric(vertical: 14),
              children: [
                Stack(
                  alignment: .center,
                  clipBehavior: .none,
                  children: [
                    const Text('定时关闭', style: titleStyle),
                    Positioned(top: 0, bottom: 0, right: 16, child: countdown),
                  ],
                ),
                const SizedBox(height: 10),
                ...{...scheduleTimeMinutes, _durationInMinutes}
                    .sorted(Comparable.compare)
                    .map(
                      (minutes) => ListTile(
                        dense: true,
                        onTap: () {
                          Navigator.pop(context);
                          _startShutdownTimer(minutes);
                        },
                        title: Text(switch (minutes) {
                          0 => '禁用',
                          _ => _format(minutes),
                        }, style: titleStyle),
                        trailing: _durationInMinutes == minutes
                            ? Icon(
                                size: 20,
                                Icons.done,
                                color: theme.colorScheme.primary,
                              )
                            : null,
                      ),
                    ),
                ListTile(
                  dense: true,
                  onTap: () =>
                      _showTimePickerDialog(context, onCountdown, setState),
                  title: const Text('自定义', style: titleStyle),
                ),
                if (!isLive) ...[
                  Builder(
                    builder: (context) {
                      void onChanged([_]) {
                        _setWaitUntilCompleted(!_waitUntilCompletedActive);
                        (context as Element).markNeedsBuild();
                      }

                      return ListTile(
                        dense: true,
                        onTap: onChanged,
                        title: const Text('额外等待视频播放完毕', style: titleStyle),
                        trailing: Transform.scale(
                          alignment: .centerRight,
                          scale: 0.8,
                          child: Switch(
                            value: _waitUntilCompletedActive,
                            onChanged: onChanged,
                          ),
                        ),
                      );
                    },
                  ),
                ],
                const SizedBox(height: 5),
                Padding(
                  padding: const .only(left: 18),
                  child: Builder(
                    builder: (context) {
                      return Row(
                        spacing: 12,
                        children: [
                          const Text('倒计时结束:', style: titleStyle),
                          ..._ShutdownType.values.map(
                            (e) => ActionRowLineItem(
                              onTap: () {
                                _shutdownType = e;
                                (context as Element).markNeedsBuild();
                              },
                              text: ' ${e.label} ',
                              selectStatus: _shutdownType == e,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    PageUtils.showVideoBottomSheet(
      context,
      maxWidth: 512,
      child: isLive ? Theme(data: ThemeUtils.darkTheme, child: child) : child,
    );
  }
}

typedef ShutdownStatefulWidgetBuilder = Widget Function(
  BuildContext context,
  Widget countdown,
  VoidCallback onCountdown,
  StateSetter setState,
);

class ShutdownPanel extends StatefulWidget {
  const ShutdownPanel({
    super.key,
    required this.builder,
    this.buildCountdownText = _kBuildCountdownText,
  });

  final ShutdownStatefulWidgetBuilder builder;
  final Widget Function(String? text) buildCountdownText;

  static Widget _kBuildCountdownText(String? text) {
    if (text == null) {
      return const SizedBox.shrink();
    }
    return Text(text);
  }

  @override
  State<ShutdownPanel> createState() => _ShutdownPanelState();
}

class _ShutdownPanelState extends State<ShutdownPanel> with ShutdownMixin {
  @override
  Widget build(BuildContext context) {
    final countdown = Obx(() => widget.buildCountdownText(countdownText.value));
    return widget.builder(context, countdown, _startTimer, setState);
  }
}

mixin ShutdownMixin<T extends StatefulWidget> on State<T> {
  Timer? _countdownTimer;
  final RxnString countdownText = RxnString(null);

  @override
  void initState() {
    super.initState();
    _startTimer();
  }

  void _updateCountdownTextEnd([String? value]) {
    _stopTimer();
    countdownText.value = value;
  }

  bool _updateCountdownText([_]) {
    if (shutdownTimerService.isWaiting) {
      _updateCountdownTextEnd('当前播放结束后关闭');
      return false;
    }
    final deadline = shutdownTimerService.deadline;
    if (deadline == null) {
      _updateCountdownTextEnd();
      return false;
    }
    final remaining = deadline.difference(DateTime.now());
    if (remaining <= .zero) {
      _updateCountdownTextEnd();
      return false;
    }
    countdownText.value = DurationUtils.formatDuration(remaining.inSeconds);
    return true;
  }

  void _startTimer() {
    _stopTimer();
    if (_updateCountdownText()) {
      _countdownTimer = .periodic(
        const Duration(seconds: 1),
        _updateCountdownText,
      );
    }
  }

  void _stopTimer() {
    if (_countdownTimer != null) {
      _countdownTimer!.cancel();
      _countdownTimer = null;
    }
  }

  @override
  void dispose() {
    _stopTimer();
    super.dispose();
  }
}
