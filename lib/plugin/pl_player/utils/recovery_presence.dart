/// 「自动恢复是否允许发生」的判定：人还在看/听播放器吗？
///
/// 真机缺陷（真机 + 复核 REVIEW-FS §2 a）：`PauseSource.system` 的暂停不再置
/// `userPaused`（lane F 的修复）之后，下面这些「人不在场」的暂停都进入看门狗
/// 的卡住计数，30s 的 `autoRefetch` 会把播放拉起来 —— 声音在口袋里响：
///
/// - 切后台（`continuePlayInBackground=false` 的默认设置）→ `visible=false`；
/// - 压栈到二级页（`didPushNext` 暂停）→ 路由栈顶不再是视频页；
/// - 来电/其它 App 抢音频焦点（`pause(isInterrupt: true)`）→ 通常同时伴随后台。
///
/// 判定规则（全部由单测钉住）：
/// - 顶层**必须**是视频页/直播间：二级页背后的播放器是「被页面故意暂停」的，
///   在那里自动恢复播放违背页面意图；
/// - 且满足其一：窗口在前台（[visible]）、在 PiP 小窗里（[inPipWindow]，
///   Android/iOS/桌面都算「人在看」）、或用户开了后台播放
///   （[keepPlayInBackground]，此时后台继续/恢复播放正是他要的）。
///
/// 反例（不得被这条判定堵死）：直播间自愈、全屏（不是路由）、PiP、后台播放
/// 设置下的卡死 —— 都属于人仍在消费播放的情况。
class RecoveryPresence {
  const RecoveryPresence._();

  static bool canAutoRecover({
    required bool isCurrVideoPage,
    required bool visible,
    required bool inPipWindow,
    required bool keepPlayInBackground,
  }) {
    if (!isCurrVideoPage) return false;
    return visible || inPipWindow || keepPlayInBackground;
  }
}
