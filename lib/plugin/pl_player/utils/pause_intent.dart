/// 暂停来源。只有用户 UI 入口（播放/暂停按钮、双击画面、控制条）算
/// [PauseSource.user]；系统与内部动作（生命周期、音频焦点、耳机拔出、
/// 内部重开、页面切换、截图等）一律是 [PauseSource.system]。
enum PauseSource { user, system }

/// `PlPlayerController.pauseIfExists` 的前置判据：只要存在播放器实例就下发
/// 暂停，**不能**再看它此刻是否在放。
///
/// mpv 缓冲（paused-for-cache）会发 `stream.playing=false` ⇒
/// `playerStatus == .paused`；拔耳机 / 通知栏暂停若在 `isPlaying` 上早退，
/// `pause()` 根本不执行、[PauseSource.user] 也不记账，缓冲填满后 mpv 自动
/// 续播（耳机已拔，声音从扬声器外放）。`PauseIntent.onPause` 幂等、
/// `pause()` 对已暂停状态也幂等，多下发一次没有副作用。
bool shouldHaltExistingPlayer({required bool hasPlayer}) => hasPlayer;

/// 音频焦点中断的类型，与 `audio_session` 的 `AudioInterruptionType` 一一对应。
///
/// 不复用插件枚举是为了让 `pl_player/utils` 保持零依赖：离线单测可以直接驱动
/// [InterruptionResumePolicy]，不需要平台通道。
enum InterruptionKind { pause, duck, unknown }

/// 音频焦点中断期间的「结束后要不要恢复播放」状态机。
///
/// 原实现（`AudioSessionHandler._shouldResume`）有三个洞：
/// - `begin` 把 `.pause` 与 `.unknown` 合并，`end` 的 `.unknown` 却是空语句
///   ⇒ `begin .unknown` 暂停后永不恢复，恢复意图停在 true 永不清零；
/// - 没有任何生命周期清除点（无 dispose、无播放器解绑），陈旧的 true 会跨
///   视频、跨播放器生效，下一个播放器被起播；
/// - 中断期间用户按暂停，`end` 照样 `play()`，与用户明确的暂停意图相反。
///
/// 规则：恢复意图只在 `begin` 时按「那一刻是否在放」置位，`end` 消费即清零；
/// `end` 时用户已表达暂停（[onUserPause] 或调用方查到的 `userPaused`）就不
/// 恢复；`duck` 只是降音量，不参与状态。
class InterruptionResumePolicy {
  bool _interrupted = false;
  bool _resumeWanted = false;

  bool get interrupted => _interrupted;

  bool get resumeWanted => _resumeWanted;

  /// 中断开始。返回 `true` 表示调用方应把播放器暂停。
  bool onBegin(InterruptionKind kind, {required bool isPlaying}) {
    if (kind == InterruptionKind.duck) {
      return false;
    }
    _interrupted = true;
    _resumeWanted = isPlaying;
    return isPlaying;
  }

  /// 中断结束。返回 `true` 表示调用方应恢复播放。
  ///
  /// `.pause` 与 `.unknown` 走同一条路（`.unknown` 不再单边丢弃）；
  /// [userPaused] 为真表示用户在这期间已表达「别放了」。
  bool onEnd(InterruptionKind kind, {required bool userPaused}) {
    if (kind == InterruptionKind.duck) {
      return false;
    }
    final resume = _resumeWanted && !userPaused;
    _interrupted = false;
    _resumeWanted = false;
    return resume;
  }

  /// 中断期间用户经通知栏/锁屏/线控键要求暂停：撤销恢复意图。
  ///
  /// 边沿触发而非持久标志：音频页的播放器不是 [PauseIntent] 的持有者，只有
  /// 这个入口能记下它的用户意图；不在中断中时本来就没有恢复意图，调用无副作用。
  void onUserPause() {
    _resumeWanted = false;
  }

  /// 播放器解绑 / 音频会话释放：丢弃未消费的恢复意图。
  void reset() {
    _interrupted = false;
    _resumeWanted = false;
  }
}

/// 音频焦点 duck 的目标音量：以第一次 duck 前的 [original] 为基准，第
/// [depth] 级按 `original / (1 + depth)` 衰减。
///
/// 旧实现是「当前音量 ×0.5 / ×2」：第二次 duck 会在已减半的音量上再减半，
/// 且把用户中途调过的音量当成恢复基准 ⇒ 重复 duck 后永久减半。
/// `depth == 0` 即恢复原音量；正深度恒小于 [original]（不会提前抬起）。
double duckVolume(double original, int depth) {
  if (depth <= 0) return original;
  return original / (1 + depth);
}

/// 多级 duck 的深度记账 + 原音量保存（B2-13）。
///
/// 只做状态与算术、不碰播放器：`onBegin`/`onEnd` 返回「应下发的音量」，
/// `null` 表示不需要下发。`onEnd` 只有深度归零才回到原音量，浅恢复只退一级。
class DuckVolumePolicy {
  int _depth = 0;
  double? _volumeBeforeDuck;

  int get depth => _depth;

  double? get volumeBeforeDuck => _volumeBeforeDuck;

  /// duck 开始，[current] 是此刻播放器的音量。第一级记住它作为恢复基准。
  double? onBegin(double current) {
    _volumeBeforeDuck ??= current;
    _depth++;
    return duckVolume(_volumeBeforeDuck!, _depth);
  }

  /// duck 结束。深度归零才返回原音量；仍在 duck 中则返回退一级后的音量。
  double? onEnd() {
    if (_depth == 0) return null;
    _depth--;
    if (_depth > 0) return duckVolume(_volumeBeforeDuck!, _depth);
    final original = _volumeBeforeDuck;
    _volumeBeforeDuck = null;
    return original;
  }

  /// 播放器解绑 / 会话释放：丢弃深度与基准，不留下未恢复的音量。
  void reset() {
    _depth = 0;
    _volumeBeforeDuck = null;
  }
}

/// 「暂停来源 → 用户意图」的记账，是 `PlPlayerController` 里
/// `userPaused` 的唯一来源（看门狗据此决定是否跳过计数与自动恢复）。
///
/// 缺陷（vivo 实测 17:16:48）：切飞行模式时日志出现 `playing=false` 且
/// `userPaused=true` —— 系统/音频焦点/内部重开引起的暂停被当成了用户暂停，
/// 看门狗于是整段跳过计数，卡死不再上报、也不再自动恢复。
///
/// 规则：
/// - 只有 [PauseSource.user] 置 `userPaused`；
/// - [PauseSource.system] 不改变用户意图（用户暂停后系统再暂停，仍是用户暂停）；
/// - `play()` 与自动播放（`_openDataSource(autoplay: true)`）清除用户意图。
class PauseIntent {
  bool userPaused = false;

  /// 用户/自动播放表达了「希望它在放」。
  void onPlay() {
    userPaused = false;
  }

  /// 收到一次暂停。[source] 决定它是否代表用户意图。
  void onPause(PauseSource source) {
    if (source == PauseSource.user) {
      userPaused = true;
    }
  }
}
