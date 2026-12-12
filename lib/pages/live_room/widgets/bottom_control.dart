import 'dart:math' as math;

import 'package:piliplusplus/common/widgets/custom_icon.dart';
import 'package:piliplusplus/models/common/video/base_quality.dart';
import 'package:piliplusplus/pages/live_room/controller.dart';
import 'package:piliplusplus/pages/video/widgets/header_mixin.dart';
import 'package:piliplusplus/plugin/pl_player/controller.dart';
import 'package:piliplusplus/plugin/pl_player/models/video_fit_type.dart';
import 'package:piliplusplus/plugin/pl_player/widgets/common_btn.dart';
import 'package:piliplusplus/plugin/pl_player/widgets/play_pause_btn.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:piliplusplus/utils/storage_key.dart';
import 'package:piliplusplus/utils/theme_utils.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class BottomControl extends StatefulWidget {
  const BottomControl({
    super.key,
    required this.plPlayerController,
    required this.liveRoomCtr,
    required this.onRefresh,
    this.subTitleStyle = const TextStyle(fontSize: 12),
    this.titleStyle = const TextStyle(fontSize: 14),
  });

  final PlPlayerController plPlayerController;
  final LiveRoomController liveRoomCtr;
  final VoidCallback onRefresh;

  final TextStyle subTitleStyle;
  final TextStyle titleStyle;

  @override
  State<BottomControl> createState() => _BottomControlState();
}

class _BottomControlState extends State<BottomControl> with HeaderMixin {
  late final LiveRoomController liveRoomCtr = widget.liveRoomCtr;
  @override
  late final PlPlayerController plPlayerController = widget.plPlayerController;
  @override
  ThemeData get theme => ThemeUtils.darkTheme;

  void _toDanmakuBlockPage() {
    if (kDebugMode || liveRoomCtr.isMainLogin) {
      Get.toNamed(
        '/liveDmBlockPage',
        parameters: {
          'roomId': liveRoomCtr.roomId.toString(),
        },
        arguments: liveRoomCtr,
      );
    } else {
      SmartDialog.showToast('账号未登录');
    }
  }

  void _toggleLiveDanmaku() {
    final newVal = !plPlayerController.enableShowLiveDanmaku.value;
    plPlayerController.enableShowLiveDanmaku.value = newVal;
    if (!plPlayerController.tempPlayerConf) {
      GStorage.setting.put(SettingBoxKey.enableShowLiveDanmaku, newVal);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Obx(
      () => LivePlayerBar(
        playPauseButton: PlayOrPauseButton(
          plPlayerController: plPlayerController,
        ),
        onRefresh: widget.onRefresh,
        onBlock: _toDanmakuBlockPage,
        enableLiveDanmaku: plPlayerController.enableShowLiveDanmaku.value,
        onToggleDanmaku: _toggleLiveDanmaku,
        onDanmakuSetting: () => showSetDanmaku(isLive: true),
        fit: plPlayerController.videoFit.value,
        onFitSelected: plPlayerController.toggleVideoFit,
        quality: liveRoomCtr.currentQn.value,
        qualityList: liveRoomCtr.acceptQnList,
        onQualitySelected: liveRoomCtr.changeQn,
        showFullscreen: !plPlayerController.isDesktopPip,
        isFullScreen: plPlayerController.isFullScreen.value,
        onToggleFullScreen: () => plPlayerController.triggerFullScreen(
          status: !plPlayerController.isFullScreen.value,
        ),
        onSecondaryTapFullScreen: () => plPlayerController.triggerFullScreen(
          status: !plPlayerController.isFullScreen.value,
          inAppFullScreen: true,
        ),
      ),
    );
  }
}

/// 直播播放器底部控制条（纯展示层：状态与回调全部由 [BottomControl] 传入）。
///
/// 窄屏降级：vivo V2454A 把「显示大小」调到最大时逻辑宽约 300dp（1440 物理 /
/// dpr≈4.8），一排固定宽度按钮 + 「画面比例」「画质」两个文字菜单要 ~335dp，
/// 真机报 `RIGHT OVERFLOWED BY 36 PIXELS`，把全屏按钮挤出屏幕。
///
/// 三档形态，宽度预算全部来自实测文本宽度（[TextPainter]）+ 按钮自己的宽度
/// 常量（[PlayOrPauseButton.width] / [ComBtn.defaultWidth]），不含硬编码屏宽：
///
/// | 形态 | 内容 | 需要宽度 |
/// |---|---|---|
/// | [labels] | 两个菜单显示文字（`Flexible` + 省略号兜底） | 215 + 文字 + 40 内边距 |
/// | [icons] | 两个菜单只显示图标，tooltip 带当前值 | 215 + 34*2 = 283 |
/// | [collapsed] | 屏蔽/弹幕设置/画面比例收进「更多」菜单 | 42 + 34*(4~5) |
///
/// 真机 300dp ⇒ 落到 [collapsed]；一切形态都保留可点区域、tooltip 与全部功能
/// （被收起的功能在「更多」菜单里）。
enum _LivePlayerBarMode { labels, icons, collapsed }

class LivePlayerBar extends StatelessWidget {
  const LivePlayerBar({
    super.key,
    required this.playPauseButton,
    required this.onRefresh,
    required this.onBlock,
    required this.enableLiveDanmaku,
    required this.onToggleDanmaku,
    required this.onDanmakuSetting,
    required this.fit,
    required this.onFitSelected,
    required this.quality,
    required this.qualityList,
    required this.onQualitySelected,
    required this.showFullscreen,
    required this.isFullScreen,
    required this.onToggleFullScreen,
    required this.onSecondaryTapFullScreen,
  });

  final Widget playPauseButton;
  final VoidCallback onRefresh;
  final VoidCallback onBlock;
  final bool enableLiveDanmaku;
  final VoidCallback onToggleDanmaku;
  final VoidCallback onDanmakuSetting;
  final VideoFitType fit;
  final ValueChanged<VideoFitType> onFitSelected;
  final LiveQuality? quality;
  final List<LiveQuality> qualityList;
  final ValueChanged<LiveQuality> onQualitySelected;
  final bool showFullscreen;
  final bool isFullScreen;
  final VoidCallback onToggleFullScreen;
  final VoidCallback onSecondaryTapFullScreen;

  static const _labelStyle = TextStyle(color: Colors.white, fontSize: 13);
  static const _itemStyle = TextStyle(color: Colors.white, fontSize: 13);

  /// 文字菜单自身的水平内边距（[_labelMenu] 里的 `Padding(horizontal: 10)`）。
  static const _labelPadding = 20.0;

  /// 文字形态的安全余量：`Flexible` 按文本宽度比例分配，恰好等于所需宽度时
  /// 小数误差会让最长的那个先被省略。
  static const _labelSlack = 8.0;

  /// 按文本宽度比例分配剩余宽度，两个文字菜单都不被无谓省略。
  static int _flexOf(double textWidth) => math.max(1, textWidth.ceil());

  /// 除两个文字菜单外的固定宽度：播放 + 刷新/屏蔽/弹幕/弹幕设置/全屏 + 3dp 间距。
  double get _fixedWidth =>
      PlayOrPauseButton.width +
      ComBtn.defaultWidth * (showFullscreen ? 5 : 4) +
      3;

  /// [labels] 形态下的实际文本宽度合计（含两个菜单的内边距）。
  double _labelWidth(BuildContext context) {
    final quality = this.quality;
    return _textWidth(context, fit.desc) +
        _labelPadding +
        (quality == null
            ? 0
            : _textWidth(context, quality.desc) + _labelPadding);
  }

  static double _textWidth(BuildContext context, String text) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: _labelStyle),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: Directionality.of(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  _LivePlayerBarMode _modeFor(BuildContext context, double maxWidth) {
    if (maxWidth >= _fixedWidth + _labelWidth(context) + _labelSlack) {
      return _LivePlayerBarMode.labels;
    }
    if (maxWidth >= _fixedWidth + ComBtn.defaultWidth * 2) {
      return _LivePlayerBarMode.icons;
    }
    return _LivePlayerBarMode.collapsed;
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const .symmetric(horizontal: 14, vertical: 13),
      child: Material(
        type: .transparency,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final mode = _modeFor(context, constraints.maxWidth);
            final collapsed = mode == _LivePlayerBarMode.collapsed;
            final showLabels = mode == _LivePlayerBarMode.labels;
            final fitItems = <PopupMenuEntry<VideoFitType>>[
              for (final boxFit in VideoFitType.values)
                PopupMenuItem<VideoFitType>(
                  height: 35,
                  padding: const EdgeInsets.only(left: 30),
                  value: boxFit,
                  child: Text(boxFit.desc, style: _itemStyle),
                ),
            ];

            return Row(
              children: [
                playPauseButton,
                ComBtn(
                  height: 30,
                  tooltip: '刷新',
                  icon: const Icon(
                    Icons.refresh,
                    size: 18,
                    color: Colors.white,
                  ),
                  onTap: onRefresh,
                ),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!collapsed) ...[
                          ComBtn(
                            height: 30,
                            tooltip: '屏蔽',
                            icon: const Icon(
                              size: 18,
                              Icons.block,
                              color: Colors.white,
                            ),
                            onTap: onBlock,
                          ),
                          const SizedBox(width: 3),
                        ],
                        ComBtn(
                          height: 30,
                          tooltip: "${enableLiveDanmaku ? '关闭' : '开启'}弹幕",
                          icon: enableLiveDanmaku
                              ? const Icon(
                                  size: 18,
                                  CustomIcons.dm_on,
                                  color: Colors.white,
                                )
                              : const Icon(
                                  size: 18,
                                  CustomIcons.dm_off,
                                  color: Colors.white,
                                ),
                          onTap: onToggleDanmaku,
                        ),
                        if (!collapsed)
                          ComBtn(
                            height: 30,
                            tooltip: '弹幕设置',
                            icon: const Icon(
                              size: 18,
                              CustomIcons.dm_settings,
                              color: Colors.white,
                            ),
                            onTap: onDanmakuSetting,
                          ),
                        if (!collapsed)
                          if (showLabels)
                            Flexible(
                              flex: _flexOf(_textWidth(context, fit.desc)),
                              child: _labelMenu<VideoFitType>(
                                tooltip: '画面比例',
                                label: fit.desc,
                                initialValue: fit,
                                onSelected: onFitSelected,
                                items: fitItems,
                              ),
                            )
                          else
                            _iconMenu<VideoFitType>(
                              tooltip: '画面比例：${fit.desc}',
                              icon: Icons.aspect_ratio,
                              initialValue: fit,
                              onSelected: onFitSelected,
                              items: fitItems,
                            ),
                        if (quality case final quality?)
                          if (showLabels)
                            Flexible(
                              flex: _flexOf(
                                _textWidth(context, quality.desc),
                              ),
                              child: _labelMenu<LiveQuality>(
                                tooltip: '画质',
                                label: quality.desc,
                                initialValue: quality,
                                onSelected: onQualitySelected,
                                items: _qualityItems(),
                              ),
                            )
                          else
                            _iconMenu<LiveQuality>(
                              tooltip: '画质：${quality.desc}',
                              icon: Icons.high_quality_outlined,
                              initialValue: quality,
                              onSelected: onQualitySelected,
                              items: _qualityItems(),
                            ),
                        if (showFullscreen)
                          ComBtn(
                            height: 30,
                            tooltip: isFullScreen ? '退出全屏' : '全屏',
                            icon: isFullScreen
                                ? const Icon(
                                    Icons.fullscreen_exit,
                                    size: 24,
                                    color: Colors.white,
                                  )
                                : const Icon(
                                    Icons.fullscreen,
                                    size: 24,
                                    color: Colors.white,
                                  ),
                            onTap: onToggleFullScreen,
                            onSecondaryTap: onSecondaryTapFullScreen,
                          ),
                        if (collapsed) _moreMenu(),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// [collapsed] 形态：屏蔽 / 弹幕设置 / 画面比例 收进「更多」，功能和 tooltip 不变。
  Widget _moreMenu() {
    return SizedBox(
      width: ComBtn.defaultWidth,
      height: 30,
      child: PopupMenuButton<VoidCallback>(
        tooltip: '更多',
        iconSize: 18,
        padding: .zero,
        onSelected: (action) => action(),
        color: Colors.black.withValues(alpha: 0.8),
        icon: const Icon(Icons.more_vert, size: 18, color: Colors.white),
        itemBuilder: (context) => [
          PopupMenuItem<VoidCallback>(
            height: 35,
            padding: const EdgeInsets.only(left: 30),
            value: onBlock,
            child: const Row(
              spacing: 8,
              children: [
                Icon(Icons.block, size: 17),
                Text('屏蔽', style: _itemStyle),
              ],
            ),
          ),
          PopupMenuItem<VoidCallback>(
            height: 35,
            padding: const EdgeInsets.only(left: 30),
            value: onDanmakuSetting,
            child: const Row(
              spacing: 8,
              children: [
                Icon(CustomIcons.dm_settings, size: 17),
                Text('弹幕设置', style: _itemStyle),
              ],
            ),
          ),
          const PopupMenuDivider(),
          for (final boxFit in VideoFitType.values)
            PopupMenuItem<VoidCallback>(
              height: 35,
              padding: const EdgeInsets.only(left: 30),
              value: () => onFitSelected(boxFit),
              child: Row(
                spacing: 8,
                children: [
                  if (boxFit == fit)
                    const Icon(Icons.check, size: 17)
                  else
                    const SizedBox(width: 17),
                  Text('画面比例：${boxFit.desc}', style: _itemStyle),
                ],
              ),
            ),
        ],
      ),
    );
  }

  List<PopupMenuEntry<LiveQuality>> _qualityItems() {
    return qualityList
        .map(
          (e) => PopupMenuItem<LiveQuality>(
            height: 35,
            padding: const EdgeInsets.only(left: 30),
            value: e,
            child: Text(e.desc, style: _itemStyle),
          ),
        )
        .toList();
  }

  Widget _labelMenu<T>({
    required String tooltip,
    required String label,
    required T initialValue,
    required ValueChanged<T> onSelected,
    required List<PopupMenuEntry<T>> items,
  }) {
    return PopupMenuButton<T>(
      tooltip: tooltip,
      initialValue: initialValue,
      onSelected: onSelected,
      color: Colors.black.withValues(alpha: 0.8),
      itemBuilder: (context) => items,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: _labelStyle,
        ),
      ),
    );
  }

  Widget _iconMenu<T>({
    required String tooltip,
    required IconData icon,
    required T initialValue,
    required ValueChanged<T> onSelected,
    required List<PopupMenuEntry<T>> items,
  }) {
    return SizedBox(
      width: ComBtn.defaultWidth,
      height: 30,
      child: PopupMenuButton<T>(
        tooltip: tooltip,
        iconSize: 18,
        padding: .zero,
        initialValue: initialValue,
        onSelected: onSelected,
        color: Colors.black.withValues(alpha: 0.8),
        itemBuilder: (context) => items,
        icon: Icon(icon, size: 18, color: Colors.white),
      ),
    );
  }
}
