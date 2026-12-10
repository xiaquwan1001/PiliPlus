/// 播放错误分类与重试/看门狗决策的纯逻辑。
///
/// 与 mpv / media_kit / Flutter 无关，便于离线单测
/// （见 `test/plugin/pl_player/player_error_policy_test.dart`）。
///
/// 分类来源是 mpv 的日志前缀（media_kit 把 `level=error` 且
/// prefix ∈ {file, ffmpeg, vd, ad, cplayer, stream} 的日志灌进
/// `Player.stream.error`），因此这里匹配的是 mpv 原始事件文本。
abstract final class PlayerErrorPolicy {
  /// 每类错误最多的重试次数（urlInvalid=refetch / transient=reopen）。
  static const int maxRetries = 3;

  /// 退避序列：第 1/2/3 次重试前分别等待 3s / 6s / 12s。
  static const List<Duration> retryBackoff = [
    Duration(seconds: 3),
    Duration(seconds: 6),
    Duration(seconds: 12),
  ];

  /// 卡住多久开始在 UI 提示。
  static const int hintStallSeconds = 10;

  /// 卡住多久自动重新获取播放地址。
  static const int autoRefetchStallSeconds = 30;

  /// 卡住多久放弃自动恢复、置为错误态。
  static const int giveUpStallSeconds = 90;

  /// 一次播放内自动 refetch 的次数上限。
  static const int maxAutoRefetches = 2;

  static const List<String> _urlInvalidPatterns = [
    'http error 403',
    'http error 404',
    'http error 410',
    'failed to open https://',
    'can not open external file',
  ];

  static const List<String> _transientPatterns = [
    'tcp: ffurl_read returned',
    'timed out',
    'timeout',
  ];

  static const List<String> _codecPatterns = [
    'could not open codec',
    'codec',
  ];

  /// 把 mpv 错误事件归纳为四类。
  ///
  /// - `urlInvalid`：HTTP 403/404/410、无法打开 https 地址 → 地址失效，应重新拉 playurl
  /// - `transient`：TCP 读失败 / 超时 → 网络抖动，重开同一地址即可
  /// - `codec`：解码器不可用 → 提示切换软解，不自动重试
  /// - `other`：其余（含 `error running`），仅上报
  static PlayerErrorKind classifyPlayerError(String event) {
    final text = event.toLowerCase();
    if (_codecPatterns.any(text.contains)) {
      return PlayerErrorKind.codec;
    }
    if (_urlInvalidPatterns.any(text.contains)) {
      return PlayerErrorKind.urlInvalid;
    }
    if (_transientPatterns.any(text.contains)) {
      return PlayerErrorKind.transient;
    }
    return PlayerErrorKind.other;
  }

  /// 给定错误类型与已尝试次数，决定下一次动作和退避时长。
  ///
  /// [attempt] 是已经执行过的重试次数（首次为 0）。
  static RetryDecision decideRetry(PlayerErrorKind kind, int attempt) {
    final RetryAction action;
    switch (kind) {
      case PlayerErrorKind.urlInvalid:
        action = RetryAction.refetch;
      case PlayerErrorKind.transient:
        action = RetryAction.reopen;
      case PlayerErrorKind.codec:
      case PlayerErrorKind.other:
        return const RetryDecision(RetryAction.none);
    }
    if (attempt >= maxRetries) {
      return const RetryDecision(RetryAction.none);
    }
    final index = attempt < 0 ? 0 : attempt;
    return RetryDecision(action, delay: retryBackoff[index]);
  }

  /// 看门狗按已累计的卡住秒数给出动作（档位映射）。
  ///
  /// 是否计数（位置前进 / 用户暂停 / 人不在场 / 播放结束）由 `WatchdogTracker`
  /// 判断：这里**没有** `playing` 参数，因为 Android 上 mpv 缓存耗尽会发
  /// `playing=false`，把它当「暂停」会让看门狗永远不报卡死。
  static WatchdogAction watchdogAction({
    required int stallSecs,
    required int refetchCount,
  }) {
    if (stallSecs <= 0) {
      return WatchdogAction.none;
    }
    if (stallSecs >= giveUpStallSeconds) {
      return WatchdogAction.giveUp;
    }
    if (stallSecs >= autoRefetchStallSeconds &&
        refetchCount < maxAutoRefetches) {
      return WatchdogAction.autoRefetch;
    }
    if (stallSecs >= hintStallSeconds) {
      return WatchdogAction.hint;
    }
    return WatchdogAction.none;
  }

  /// 一次 `stream.error` 的完整处理决定：`PlPlayerController._handlePlayerError`
  /// 只按返回的 [PlayerErrorAction] 接线，不再自己判断直播/点播。
  ///
  /// [budget] 只读；占额度（`urlInvalid += 1` / `transient += 1`）由调用方在
  /// 真正排定重试时写入，因此本函数可重复调用、便于单测。
  ///
  /// 直播与点播共用分类/退避/预算，差别只在动作：
  /// - 直播 `urlInvalid` = 重新拉流、`transient` = 重连当前地址，且都不受
  ///   「缓冲中且 buffered == 0」限制；
  /// - 点播 `transient` 只在缓冲中且无数据时才重开，避免打断已自行恢复的播放；
  /// - 预算用尽时直播额外置 `DataStatus.error`：直播页没有错误占位之外的
  ///   兜底，否则会一直停在「加载中」（AUDIT §2.1 P0-3）。
  static PlayerErrorAction decideAction({
    required bool isLive,
    required PlayerErrorKind kind,
    required RecoveryBudget budget,
  }) {
    switch (kind) {
      case PlayerErrorKind.codec:
        return const PlayerErrorAction(PlayerErrorActionKind.hintCodec);
      case PlayerErrorKind.other:
        return const PlayerErrorAction(PlayerErrorActionKind.report);
      case PlayerErrorKind.urlInvalid:
      case PlayerErrorKind.transient:
        break;
    }
    final attempts = kind == PlayerErrorKind.urlInvalid
        ? budget.urlInvalid
        : budget.transient;
    final decision = decideRetry(kind, attempts);
    if (!decision.shouldRetry) {
      return PlayerErrorAction(
        PlayerErrorActionKind.exhausted,
        errorText: kind == PlayerErrorKind.urlInvalid
            ? '播放地址已失效，重新获取失败'
            : '网络连接不稳定，重试次数已用完',
        tryCandidateRotation: kind == PlayerErrorKind.urlInvalid,
        setErrorState: isLive,
      );
    }
    if (kind == PlayerErrorKind.urlInvalid) {
      return PlayerErrorAction(
        PlayerErrorActionKind.refetch,
        delay: decision.delay,
        toast: isLive ? '直播连接中断，正在重连' : '播放地址已失效，正在重新获取',
      );
    }
    return PlayerErrorAction(
      PlayerErrorActionKind.reopen,
      delay: decision.delay,
      toast: isLive ? '直播连接中断，正在重连' : '视频链接打开失败，重试中',
      requiresBufferStall: !isLive,
    );
  }
}

/// 播放错误分类。
enum PlayerErrorKind { urlInvalid, transient, codec, other }

/// `refetchAndPlay` 的恢复路径选择。
///
/// [refetchDataSource] 由页面注入、**从不清空**，而 `PlPlayerController` 是全
/// 进程单例：只看「有没有回调」会把直播带去拉视频页的 playurl。所以直播页
/// 自己在构造时就把回调换成「重新取本房间 playurl」、`onClose` 再复原
/// （见 `live_room/controller.dart`）——选路只看 [hasRefetchDataSource]。
enum RecoveryPath {
  /// 重开当前 media（页面没有注入 refetch 回调时的兜底）。
  reopenCurrent,

  /// 调页面注入的 refetch 取新地址。
  refetchFromPage,
}

/// 有 refetch 回调就重取，否则重开当前地址。
///
/// 直播地址（`UrlInfo.extra` 是带签名的 query）会过期，重开同一地址永远
/// 救不回来（F1-01）；[isLive] 保留在签名里给调用方与日志表达语义，不再参与
/// 选路——让 `isLive` 优先会让直播永远走不到页面注入的重取回调。
RecoveryPath recoveryPathFor({
  required bool isLive,
  required bool hasRefetchDataSource,
}) => hasRefetchDataSource
    ? RecoveryPath.refetchFromPage
    : RecoveryPath.reopenCurrent;

/// `stream.error` 的处理档位（[PlayerErrorPolicy.decideAction] 的结果）。
enum PlayerErrorActionKind {
  /// 只上报日志，不做恢复动作。
  report,

  /// 解码器不可用：提示切换软解，不重试。
  hintCodec,

  /// 退避后重新获取播放地址（直播为「重连」）。
  refetch,

  /// 退避后重开同一地址。
  reopen,

  /// 预算用尽：先试 `backup_url` 候选（可选），再把错误落到 UI。
  exhausted,
}

/// [PlayerErrorPolicy.decideAction] 的结果；控制器只读字段、不再自行判断。
class PlayerErrorAction {
  const PlayerErrorAction(
    this.kind, {
    this.delay,
    this.toast,
    this.requiresBufferStall = false,
    this.errorText,
    this.tryCandidateRotation = false,
    this.setErrorState = false,
  });

  final PlayerErrorActionKind kind;

  /// [PlayerErrorActionKind.refetch] / [PlayerErrorActionKind.reopen] 的退避时长。
  final Duration? delay;

  /// 排定重试时给用户的提示；null 表示不提示。
  final String? toast;

  /// 只有「缓冲中且 `buffered == 0`」时才真正重开（点播 transient 的既有语义）。
  final bool requiresBufferStall;

  /// [PlayerErrorActionKind.exhausted] 的错误占位文案。
  final String? errorText;

  /// [PlayerErrorActionKind.exhausted] 时是否先试备用地址轮换。
  final bool tryCandidateRotation;

  /// [PlayerErrorActionKind.exhausted] 时是否置 `DataStatus.error`。
  final bool setErrorState;
}

/// 一次重试动作。
enum RetryAction { refetch, reopen, none }

/// 看门狗动作档位。
enum WatchdogAction { none, hint, autoRefetch, giveUp }

/// [PlayerErrorPolicy.decideRetry] 的结果。
class RetryDecision {
  const RetryDecision(this.action, {this.delay});

  final RetryAction action;

  /// null 表示不重试。
  final Duration? delay;

  bool get shouldRetry => action != RetryAction.none && delay != null;

  @override
  bool operator ==(Object other) =>
      other is RetryDecision && other.action == action && other.delay == delay;

  @override
  int get hashCode => Object.hash(action, delay);
}

/// 一次媒体会话内的恢复预算（自动 refetch / 流错误重试 / 放弃标记）。
///
/// 之前把计数放在 controller 里、progress 时直接清零，导致
/// 「卡住 → refetch → 前进几秒 → 再卡」可以无限重取、90s giveUp 永远
/// 到不了。预算规则：
/// - `resetForNewMedia()` 只在新媒体（用户打开/切 P/换画质）时调用；
/// - 自动 refetch 与流错误重试用 [autoRefetch]/[urlInvalid]/[transient]
///   各自累计，refetch 本身**不**清预算；
/// - 连续健康前进累计 [healthyDecaySeconds] 秒才衰减 1 次（长视频恢复
///   久了可以重新获得重试额度），卡住立即清零健康计数；
/// - [gaveUp] 只能由 [resetForNewMedia] 或 [onSelfRecovered] 解除。
class RecoveryBudget {
  RecoveryBudget();

  /// 连续健康前进多少秒才衰减一次预算。
  static const int healthyDecaySeconds = 30;

  int autoRefetch = 0;
  int urlInvalid = 0;
  int transient = 0;
  bool gaveUp = false;

  int _healthySecs = 0;

  /// 看门狗发现「正在播放但进度未前进」：健康计数清零。
  void onStallTick() {
    _healthySecs = 0;
  }

  /// 看门狗发现进度前进：累计健康时长，满 [healthyDecaySeconds] 后
  /// 各类计数各减 1（不低于 0）。返回是否真的发生了衰减。
  bool onProgressTick({int secs = 2}) {
    if (gaveUp) return false;
    _healthySecs += secs;
    if (_healthySecs < healthyDecaySeconds) return false;
    _healthySecs = 0;
    var decayed = false;
    if (autoRefetch > 0) {
      autoRefetch -= 1;
      decayed = true;
    }
    if (urlInvalid > 0) {
      urlInvalid -= 1;
      decayed = true;
    }
    if (transient > 0) {
      transient -= 1;
      decayed = true;
    }
    return decayed;
  }

  /// 开始一次自动 refetch（占用一次额度）。
  void onRefetchStarted() {
    autoRefetch += 1;
  }

  /// 用户打开新视频 / 切 P / 换画质：重置整个会话预算。
  void resetForNewMedia() {
    autoRefetch = 0;
    urlInvalid = 0;
    transient = 0;
    gaveUp = false;
    _healthySecs = 0;
  }

  /// 90s 卡死：停止自动恢复，直到 [resetForNewMedia] 或 [onSelfRecovered]。
  void giveUpNow() {
    gaveUp = true;
  }

  /// 自发恢复（看门狗观测到连续健康前进，错误占位已被撤）：算一次新的恢复
  /// 会话 —— 解除 [gaveUp] 并归还自动重取的额度。
  ///
  /// 否则「自愈过一次的会话」永久处于预算耗尽态：下一次卡死 30s 不再重取、
  /// 90s 的 `giveUp` 分支也被 `if (gaveUp) return` 挡住（没有「自动恢复已停止」
  /// 文案、没有错误占位），用户只剩「卡住 Ns，点按重试」可点。
  void onSelfRecovered() {
    autoRefetch = 0;
    gaveUp = false;
    _healthySecs = 0;
  }
}
