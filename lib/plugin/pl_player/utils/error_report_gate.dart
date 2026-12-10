/// 错误上报去重闸门。
///
/// 真机问题（vivo 实测，2026-12-10）：断网/解码器失败时，上游已有两条报错通道
/// —— `stream.log`（debug 下每条 error/fatal 都 `Utils.reportError`）与
/// `hintCodec`（每次命中都 `SmartDialog.showToast`）。我们新加的自动重取/重开
/// 会让同一条错误在一次断网里**反复出现**，于是用户看到「重复报错」弹窗队列。
///
/// 这里不改变“要不要报”的判定（那是 `PlayerErrorPolicy` 的事），只做两件事：
/// - [shouldReport]：同一 key 在 [window] 内只放行一次（周期性重试不会每 3s 弹一次）；
/// - [oncePerMedia]：同一 key 在本媒体会话内只放行一次（解码器提示这类“说一次就够”）。
///
/// 时钟可注入，便于离线单测；没有全局状态。
class ErrorReportGate {
  ErrorReportGate({
    DateTime Function()? clock,
    this.window = const Duration(seconds: 10),
    this.maxKeys = 64,
  }) : _clock = clock ?? DateTime.now;

  /// 同一 key 的重复上报窗口。
  final Duration window;

  /// 窗口表上限，避免长时间会话里无限增长（超过后按时间清理）。
  final int maxKeys;

  final DateTime Function() _clock;
  final Map<String, DateTime> _lastReported = {};
  final Set<String> _reportedThisMedia = {};

  /// 时间窗去重：首报放行，[window] 内重复上报丢弃。
  bool shouldReport(String key) {
    final now = _clock();
    final last = _lastReported[key];
    if (last != null && now.difference(last) < window) return false;
    _lastReported[key] = now;
    if (_lastReported.length > maxKeys) {
      _lastReported.removeWhere((_, at) => now.difference(at) >= window);
    }
    return true;
  }

  /// 媒体会话内只报一次：同一 key 在 [resetForNewMedia] 之前只放行一次。
  bool oncePerMedia(String key) => _reportedThisMedia.add(key);

  /// 新媒体（用户打开/切 P/换画质）开始时调用，重新允许“说一次就够”的提示。
  void resetForNewMedia() => _reportedThisMedia.clear();

  /// 供测试断言内部状态，不做业务使用。
  int get trackedKeys => _lastReported.length;
}
