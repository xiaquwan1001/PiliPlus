import 'dart:async';
import 'dart:io' show Platform;

import 'package:piliplusplus/common/widgets/loading_widget/http_error.dart';
import 'package:piliplusplus/common/widgets/loading_widget/loading_widget.dart';
import 'package:piliplusplus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:piliplusplus/common/widgets/view_sliver_safe_area.dart';
import 'package:piliplusplus/utils/device_utils.dart';
import 'package:piliplusplus/utils/dlna_utils.dart';
import 'package:piliplusplus/utils/permission_handler.dart';
import 'package:dlna_dart/dlna.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 一次投屏切换（F1-09）：串行化、成功后才提交、失败给可见提示。
///
/// 旧的 `onTap` 里裸 await 有三个问题：旧设备的 `pause()` 一抛就再也到不了
/// `setUrl`；`_lastDevice` 先提交再请求，同一设备失败后无法重试（`isCurr` 早退）；
/// 全程无反馈，最坏要等 30s 超时。
class DlnaCaster {
  DlnaCaster({
    required this.url,
    this.title,
    this.onError,
    this.onCast,
  });

  final String url;
  final String? title;

  /// 失败反馈（默认 toast；单测注入收集器）。
  final void Function(String message)? onError;

  /// 成功后通知视图重建（高亮当前设备）。
  final VoidCallback? onCast;

  DLNADevice? device;
  String? deviceKey;
  bool _casting = false;

  bool isCurrent(String key) => key == deviceKey;

  void reset() {
    device = null;
    deviceKey = null;
  }

  /// F1-10「停止投屏」：对当前设备发 stop（不是 pause），并清掉当前状态。
  /// 退出页面（dispose）与重新搜索前调用；失败静默（设备可能已离线）。
  Future<void> stopCurrent() async {
    final current = device;
    reset();
    if (current != null) {
      await _stopQuietly(current);
    }
  }

  /// 切到 [device]：成功提交状态并返回 true；失败保持原状（可对同一设备重试）
  /// 并返回 false。在飞期间的重入直接丢弃，防连点。
  Future<bool> castTo(DLNADevice target, String key) async {
    if (_casting) return false;
    _casting = true;
    final previous = device;
    try {
      if (previous != null) {
        // F1-10：切设备要真正停掉旧设备（stop 而非 pause，部分电视收到
        // pause 会继续播）。旧设备可能已离线：失败只影响它自己，不得挡住新设备。
        unawaited(_stopQuietly(previous));
      }
      normalizeLegacyDlnaControlUrls(target);
      await target.setUrl(url, title: title ?? '');
      await target.play();
      device = target;
      deviceKey = key;
      onCast?.call();
      return true;
    } catch (_) {
      (onError ?? SmartDialog.showToast)('投屏失败，请重试');
      return false;
    } finally {
      _casting = false;
    }
  }

  static Future<void> _stopQuietly(DLNADevice device) async {
    try {
      await device.stop();
    } catch (_) {}
  }
}

class DLNAPage extends StatefulWidget {
  const DLNAPage({super.key});

  @override
  State<DLNAPage> createState() => _DLNAPageState();
}

class _DLNAPageState extends State<DLNAPage> {
  final _searcher = DLNAManager();
  final Map<String, DLNADevice> _deviceList = {};
  late final _url = Get.parameters['url']!;
  late final _title = Get.parameters['title'];

  Timer? _timer;
  bool _isSearching = false;
  PermissionStatus? _permissionStatus;
  String? _searchError;

  late final DlnaCaster _caster = DlnaCaster(
    url: _url,
    title: _title,
    onCast: () {
      if (mounted) setState(() {});
    },
  );

  @override
  void initState() {
    super.initState();
    _onSearch(isInit: true);
  }

  Future<void> _onSearch({bool isInit = false}) async {
    if (_isSearching) return;
    _isSearching = true;
    _permissionStatus = null;
    _searchError = null;
    if (!isInit && mounted) {
      _caster.reset();
      _deviceList.clear();
      setState(() {});
    }
    try {
      // PiliPlus targets API 37; older systems do not require this permission.
      if (Platform.isAndroid && DeviceUtils.sdkInt >= 37) {
        final status = await Permission.accessLocalNetwork.request();
        if (!mounted) return;
        _permissionStatus = status;
        if (!status.isGranted) return;
      }
      final deviceManager = await _searcher.start();
      if (!mounted) return;
      _timer = Timer(const Duration(seconds: 20), _searcher.stop);
      await for (final deviceList in deviceManager.devices.stream) {
        if (mounted) {
          _deviceList.addAll(deviceList);
          setState(() {});
        }
      }
    } catch (_) {
      _searchError = '搜索设备失败，请检查网络后重试';
    } finally {
      _timer?.cancel();
      _timer = null;
      _searcher.stop();
      if (mounted) {
        setState(() {
          _isSearching = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    _searcher.stop();
    // F1-10：退出投屏页要真正停掉在播的设备（stop 而非只清状态）。
    unawaited(_caster.stopCurrent());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    return SimpleScaffold(
      appBar: AppBar(
        title: const Text('投屏'),
        actions: [
          IconButton(
            tooltip: '搜索',
            onPressed: _onSearch,
            icon: const Icon(Icons.refresh),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          if (_isSearching) linearLoading,
          ViewSliverSafeArea(sliver: _buildBody(colorScheme)),
        ],
      ),
    );
  }

  Widget _buildBody(ColorScheme colorScheme) {
    if (!_isSearching && _deviceList.isEmpty) {
      if (_permissionStatus case final status? when !status.isGranted) {
        final permanentlyDenied = status.isPermanentlyDenied;
        return HttpError(
          errMsg: permanentlyDenied
              ? '局域网权限未授权，请在系统设置中允许附近的设备，返回后点击搜索'
              : '需要局域网权限才能搜索投屏设备',
          btnText: permanentlyDenied ? '前往设置' : '授予权限',
          onReload: permanentlyDenied ? openAppSettings : _onSearch,
        );
      }
      return HttpError(
        errMsg: _searchError ?? '没有设备',
        onReload: _onSearch,
      );
    }
    if (_deviceList.isNotEmpty) {
      final keys = _deviceList.keys.toList();
      return SliverList.builder(
        itemCount: keys.length,
        itemBuilder: (context, index) {
          final key = keys[index];
          final device = _deviceList[key]!;
          final isCurr = _caster.isCurrent(key);
          return ListTile(
            title: Text(
              device.info.friendlyName,
              style: isCurr ? TextStyle(color: colorScheme.primary) : null,
            ),
            subtitle: Text(key),
            onTap: () {
              if (isCurr) return;
              // 失败在 castTo 内部收敛（toast + 不提交状态），这里不关心结果。
              unawaited(_caster.castTo(device, key));
            },
          );
        },
      );
    }
    return const SliverToBoxAdapter();
  }
}
