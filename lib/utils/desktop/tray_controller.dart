import 'dart:io' show Platform;

import 'package:piliplusplus/common/assets.dart';
import 'package:piliplusplus/common/constants.dart';
import 'package:piliplusplus/utils/desktop/window_controller.dart';
import 'package:piliplusplus/utils/storage_pref.dart';
import 'package:flutter/foundation.dart';
import 'package:tray_manager/tray_manager.dart' as tray_manager show Image;
import 'package:tray_manager/tray_manager.dart';

class TrayController {
  TrayController._();
  static TrayController get instance => _instance;
  static final TrayController _instance = TrayController._();

  TrayIcon? _trayIcon;
  tray_manager.Image? _icon;
  int? _trayListenerId;
  Menu? _trayMenu;
  final List<(MenuItem, int)> _trayMenuItems = <(MenuItem, int)>[];

  final bool showTrayIcon = Pref.showTrayIcon;

  /// 托盘图标是否真的挂上了。`showTrayIcon` 只是用户设置，`TrayIcon.create()`
  /// 失败（老 tray_manager 无 SNI watcher）时它是 true 但根本没有入口 ⇒
  /// 「关闭即隐藏」必须按这个 getter 判，否则窗口藏了就无法恢复（Batch4 F3-03）。
  bool get available => _trayIcon != null;

  void init() {
    if (!showTrayIcon) return;

    assert(_trayIcon == null);

    final trayIcon = TrayIcon.create();
    if (trayIcon == null) {
      if (kDebugMode) {
        debugPrint('TrayIcon.create() returned null: 关闭窗口将直接退出');
      }
      return;
    }

    _trayIcon = trayIcon;
    _trayListenerId = trayIcon.addListener(_trayListener);
    _icon = ImageAsset.fromAsset(
      Platform.isWindows ? Assets.logoIco : Assets.logoLarge,
    );
    trayIcon
      ..icon = _icon
      ..setTooltip(Constants.appName);

    final trayMenu = Menu.create();
    if (trayMenu != null) {
      _trayMenu = trayMenu;
      _addTrayMenuItem(trayMenu, '显示窗口', WindowController.instance.show);
      trayMenu.addSeparator();
      _addTrayMenuItem(
        trayMenu,
        '退出 ${Constants.appName}',
        WindowController.instance.onClose,
      );
      trayIcon.setContextMenu(_trayMenu);
    }

    trayIcon.setVisible(true);

    // "KDE: Activate on a click, ContextMenu on a right click"。
    if (Platform.isLinux) {
      trayIcon.setContextMenuTrigger(.rightClicked);
    }
  }

  void _addTrayMenuItem(Menu menu, String label, void Function() onTap) {
    final item = MenuItem.createWithLabelAndType(label, .normal);
    if (item == null) return;
    final id = item.addListener((MenuEvent event) {
      if (event is MenuItemClickedEvent) {
        onTap();
      }
    });
    _trayMenuItems.add((item, id));
    menu.addItem(item);
  }

  Future<void> _trayListener(TrayIconEvent event) async {
    switch (event) {
      case TrayIconClickedEvent():
        WindowController.instance.toggleVisibility();
      case TrayIconRightClickedEvent():
        _trayIcon!.openContextMenu();
      case TrayIconDoubleClickedEvent():
    }
  }

  void dispose() {
    if (!showTrayIcon) return;

    for (final (item, id) in _trayMenuItems) {
      item
        ..removeListener(id)
        ..dispose();
    }
    _trayMenuItems.clear();

    _trayMenu?.dispose();
    _trayMenu = null;

    _icon?.dispose();
    _icon = null;

    _trayIcon
      ?..removeListener(_trayListenerId!)
      ..dispose();
    _trayIcon = null;
  }
}
