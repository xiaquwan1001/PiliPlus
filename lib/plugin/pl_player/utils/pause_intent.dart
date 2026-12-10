/// 暂停来源。只有用户 UI 入口（播放/暂停按钮、双击画面、控制条）算
/// [PauseSource.user]；系统与内部动作（生命周期、音频焦点、耳机拔出、
/// 内部重开、页面切换、截图等）一律是 [PauseSource.system]。
enum PauseSource { user, system }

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
