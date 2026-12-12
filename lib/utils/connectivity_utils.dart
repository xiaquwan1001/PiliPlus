import 'dart:async';
import 'dart:io' show Platform;

import 'package:piliplusplus/utils/platform_utils.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart' show ChangeNotifier, visibleForTesting;
import 'package:nm/nm.dart';

/// 「网络刚恢复」信号：页面订阅后**自己**决定要不要重放一次读请求。
///
/// 只广播、不重放：写操作（弹幕/评论/投币/收藏）绝不能因为恢复而自动重发，
/// 那会变成静默重复提交。页面接线属于后续工作，本类只提供钩子。
class NetworkRecoverySignal extends ChangeNotifier {
  NetworkRecoverySignal({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  int _generation = 0;

  /// 恢复代次：每恢复一次 +1；页面记住自己处理过的代次可避免重复触发。
  int get generation => _generation;

  DateTime? _lastRecoveredAt;

  /// 最近一次恢复的时刻；从未恢复过为 null。
  DateTime? get lastRecoveredAt => _lastRecoveredAt;

  /// 页面侧判断：自己上次处理到 [handled] 代次之后是否又恢复过。
  bool isNewerThan(int handled) => _generation > handled;

  void notifyRecovered() {
    _generation++;
    _lastRecoveredAt = _clock();
    notifyListeners();
  }
}

abstract final class ConnectivityUtils {
  static Future<bool> get isWiFi async {
    try {
      if (Platform.isLinux) {
        final client = NetworkManagerClient();
        try {
          await client.connect();
          return switch (client.metered) {
            NetworkManagerMetered.yes ||
            NetworkManagerMetered.guessYes => false,
            _ => true,
          };
        } finally {
          await client.close();
        }
      }
      return PlatformUtils.isMobile &&
          (await Connectivity().checkConnectivity()).contains(
            ConnectivityResult.wifi,
          );
    } catch (_) {
      return true;
    }
  }

  /// 「刚恢复」信号。页面拿它做一次显式的读请求重试；不接线的页面行为不变。
  static final recovery = NetworkRecoverySignal();

  /// 支持监听连通性变化的平台。旧实现只接 iOS，Android/桌面在飞行模式
  /// 恢复后只能靠 10s 超时兜底，连接池依旧绑在已失效的接口上。
  static bool get canWatchConnectivity =>
      Platform.isAndroid ||
      Platform.isIOS ||
      Platform.isLinux ||
      Platform.isWindows ||
      Platform.isMacOS;

  /// 上一次事件是否断网；首帧未知一律按「在线」处理。
  static bool _wasOffline = false;

  static bool _pendingRecovered = false;

  static Timer? _debounce;

  /// 单个事件是否表示断网：空列表（老版本插件）与全 none 都算。
  @visibleForTesting
  static bool isOffline(List<ConnectivityResult> result) =>
      result.isEmpty ||
      result.every((item) => item == ConnectivityResult.none);

  /// 纯状态机：返回本次事件是否构成「断网 → 恢复」跃迁，并推进内部状态。
  ///
  /// 任何**连接方式**变化（WiFi↔蜂窝）都要重建连接池——旧池绑在旧接口上，
  /// 但只有 none → 非 none 才算「刚恢复」，不该给页面发信号。
  @visibleForTesting
  static bool onConnectivityEvent(List<ConnectivityResult> result) {
    final offline = isOffline(result);
    final recovered = !offline && _wasOffline;
    _wasOffline = offline;
    return recovered;
  }

  /// 接线：连通性变化 → 防抖 → 重建连接池 → （若刚从断网恢复）广播信号。
  ///
  /// [rebuildPool] 由 `Request` 提供，必须真的重建而不是只 `close()`。
  /// **幂等**：重复调用不会重复订阅（调用方是 `Request.startNetworkWatch()`，
  /// 必须在 `WidgetsFlutterBinding.ensureInitialized()` 之后）。
  static bool _watching = false;

  static void watchConnectivity(
    void Function() rebuildPool, {
    Duration debounce = const Duration(milliseconds: 500),
  }) {
    if (!canWatchConnectivity || _watching) return;
    _watching = true;
    try {
      Connectivity().onConnectivityChanged.skip(1).listen((result) {
        if (isOffline(result)) {
          onConnectivityEvent(result);
          return;
        }
        // 累积到防抖窗口里：窗口内连续两次在线事件不能互相覆盖掉「恢复」。
        _pendingRecovered = _pendingRecovered || onConnectivityEvent(result);
        _debounce?.cancel();
        _debounce = Timer(debounce, () {
          final recovered = _pendingRecovered;
          _pendingRecovered = false;
          rebuildPool();
          if (recovered) recovery.notifyRecovered();
        });
      });
    } catch (_) {
      // 平台不支持/插件缺失时保持原行为：靠超时兜底。
    }
  }

  /// 仅测试用：复位跨用例共享的状态。
  @visibleForTesting
  static void resetForTest() {
    _wasOffline = false;
    _pendingRecovered = false;
    _debounce?.cancel();
    _debounce = null;
  }
}
