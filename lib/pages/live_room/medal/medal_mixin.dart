import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/models_new/live/live_fans_medal/item.dart';
import 'package:piliplusplus/pages/common/publish/publish_route.dart';
import 'package:piliplusplus/pages/fans_medal/medal_setting_mixin.dart';
import 'package:piliplusplus/pages/fans_medal/view.dart';
import 'package:piliplusplus/pages/live_room/controller.dart';
import 'package:piliplusplus/pages/member/widget/medal_widget.dart';
import 'package:piliplusplus/utils/theme_utils.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

mixin LiveMedalMixin<T extends StatefulWidget>
    on State<T>, MedalSettingMixin<T> {
  ColorScheme get colorScheme;
  LiveRoomController get liveController;

  Widget? get medalBtn {
    if (liveController.isMainLogin) return Obx(buildMedalBtn);
    return null;
  }

  Widget buildMedalBtn() {
    final medal = liveController.medal.value;
    if (medal != null) {
      return GestureDetector(
        behavior: .translucent,
        onTap: showMedalDialog,
        child: Padding(
          padding: const .symmetric(vertical: 5),
          child: MedalWidget.fromMedalInfo(
            medal: medal,
            padding: MedalWidget.mediumPadding,
          ),
        ),
      );
    } else if (liveController.hasMedal) {
      return GestureDetector(
        behavior: .translucent,
        onTap: showMedalDialog,
        child: Container(
          margin: const .symmetric(vertical: 5),
          padding: const .symmetric(horizontal: 4, vertical: 3),
          decoration: BoxDecoration(
            border: .all(color: Colors.white70),
            borderRadius: const .all(.circular(4)),
          ),
          child: const Text(
            '未佩戴',
            style: TextStyle(color: Colors.white70, fontSize: 12, height: 1),
            strutStyle: StrutStyle(fontSize: 12, height: 1, leading: 0),
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }

  Future<void> showMedalDialog({bool refresh = true}) async {
    liveController.getUserMedal();
    final medalController = liveController.medalController;
    await medalController.onRefresh();
    if (!mounted) return;
    switch (medalController.loadingState.rawValue) {
      case Success(:final response):
        if (response != null && response.isNotEmpty) {
          showDialog(
            context: context,
            builder: (context) => Theme(
              data: ThemeUtils.darkTheme,
              child: AlertDialog(
                contentPadding: const .symmetric(vertical: 10),
                constraints: const BoxConstraints(
                  minWidth: 380,
                  maxWidth: 380,
                  maxHeight: 420,
                ),
                title: const Text('我的粉丝勋章'),
                content: showMedalList(context, response),
              ),
            ),
          );
        }
      case Loading _ || Error _:
        return;
    }
  }

  Widget? showMedalList(BuildContext dialogCtx, List<FansMedalItem> response) {
    var length = response.length;
    final list = CustomScrollView(
      shrinkWrap: true,
      slivers: [
        SliverList.builder(
          itemCount: response.length,
          itemBuilder: (context, index) {
            if (!medalController.isEnd && index == response.length - 1) {
              medalController.onLoadMore().whenComplete(() {
                if (length != response.length && dialogCtx.mounted) {
                  (dialogCtx as Element).markNeedsBuild();
                }
              });
            }

            final item = response[index];
            return MedalListTile(
              item: item,
              onTap: () async {
                final isWearing = item.medal.wearingStatus == 1;
                final updated = isWearing
                    ? await medalController.onTakeOff(item, refresh: false)
                    : await medalController.onWear(item, refresh: false);
                if (!mounted) return;
                if (updated) {
                  if (context.mounted) {
                    (context as Element).markNeedsBuild();
                  }
                  final res = await liveController.getUserMedal();
                  if (!isWearing && res && mounted) {
                    final medal = liveController.medal.rawValue;
                    if (medal != null && medal.id != item.uinfoMedal.id) {
                      SmartDialog.showToast('该直播间不支持展示其他粉丝牌');
                    }
                  }
                }
              },
            );
          },
        ),
      ],
    );

    return Column(
      mainAxisSize: .min,
      crossAxisAlignment: .start,
      children: [
        Flexible(child: list),
        Padding(
          padding: const .symmetric(horizontal: 24),
          child: Row(
            mainAxisAlignment: .spaceBetween,
            children: [
              GestureDetector(
                behavior: .translucent,
                onTap: () => {Get.back(), showMedalSettingDialog()},
                child: Padding(
                  padding: const .symmetric(vertical: 8),
                  child: Text(
                    '展示设置',
                    style: TextStyle(color: colorScheme.primary),
                  ),
                ),
              ),
              GestureDetector(
                behavior: .translucent,
                onTap: () => {
                  Get.back(),
                  Get.key.currentState!
                      .push(
                        PublishRoute(
                          transitionDuration: const Duration(milliseconds: 150),
                          pageBuilder: (_, _, _) => const FansMedalPage(),
                          transitionBuilder: (_, animation, _, child) =>
                              FadeTransition(opacity: animation, child: child),
                        ),
                      )
                      .whenComplete(liveController.getUserMedal),
                },
                child: Padding(
                  padding: const .symmetric(vertical: 8),
                  child: Text(
                    '勋章管理',
                    style: TextStyle(color: colorScheme.primary),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 粉丝勋章列表的一行（`showMedalList` 的 item）。
///
/// `ListTile.title` 里的「勋章牌 + 主播昵称」两段文案都来自服务端，长度不可控；
/// 有效宽最窄约 93 dp（硬件 300 dp ÷ 界面缩放 1.15 ⇒ 260.9 dp 对话框，扣掉
/// ListTile 的 leading/内边距后是 title 宽）。`Row + Flexible` 时昵称只剩 ~23 dp，
/// 只够画一个省略号（等于整体消失）；`Wrap` 在放不下时把昵称换到下一行，拿到
/// 整行可用宽（≥ 4 字），两段都能读，且任何宽度都不溢出。
class MedalListTile extends StatelessWidget {
  const MedalListTile({super.key, required this.item, required this.onTap});

  final FansMedalItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      dense: true,
      leading: Radio(
        value: item.medal.wearingStatus,
        // ignore: deprecated_member_use
        groupValue: 1,
        // ignore: deprecated_member_use
        onChanged: (value) {},
        visualDensity: .compact,
        materialTapTargetSize: .shrinkWrap,
      ),
      onTap: onTap,
      title: Wrap(
        spacing: 10,
        runSpacing: 2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          ConstrainedBox(
            constraints: const .new(minWidth: 60),
            child: Align(
              widthFactor: 1,
              alignment: .centerLeft,
              child: MedalWidget.fromMedalInfo(
                medal: item.uinfoMedal,
                padding: MedalWidget.mediumPadding,
              ),
            ),
          ),
          Text(
            item.anchorInfo.nickName,
            maxLines: 1,
            overflow: .ellipsis,
            style: const TextStyle(fontSize: 14),
          ),
        ],
      ),
    );
  }
}
