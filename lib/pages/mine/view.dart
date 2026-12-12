import 'dart:async';

import 'package:piliplusplus/common/assets.dart';
import 'package:piliplusplus/common/style.dart';
import 'package:piliplusplus/common/style/app_metrics.dart';
import 'package:piliplusplus/common/widgets/flutter/list_tile.dart';
import 'package:piliplusplus/common/widgets/flutter/refresh_indicator.dart';
import 'package:piliplusplus/common/widgets/image/network_img_layer.dart';
import 'package:piliplusplus/common/widgets/player_bar.dart';
import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/models/common/mine_tab_type.dart';
import 'package:piliplusplus/models/common/nav_bar_config.dart';
import 'package:piliplusplus/pages/common/common_page.dart';
import 'package:piliplusplus/pages/home/view.dart';
import 'package:piliplusplus/pages/login/controller.dart';
import 'package:piliplusplus/pages/main/controller.dart';
import 'package:piliplusplus/pages/mine/controller.dart';
import 'package:piliplusplus/pages/mine/widgets/fav_item.dart';
import 'package:piliplusplus/pages/mine/widgets/history_item.dart';
import 'package:piliplusplus/pages/mine/widgets/later_item.dart';
import 'package:piliplusplus/pages/mine/widgets/sub_item.dart';
import 'package:piliplusplus/utils/bili_utils.dart';
import 'package:piliplusplus/utils/extension/get_ext.dart';
import 'package:piliplusplus/utils/extension/num_ext.dart';
import 'package:piliplusplus/utils/extension/theme_ext.dart';
import 'package:piliplusplus/utils/platform_utils.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:flutter_svg/svg.dart';
import 'package:get/get.dart';
import 'package:material_design_icons_flutter/material_design_icons_flutter.dart';
import 'package:material_ui/material_ui.dart' hide ListTile;

/// 可取消的延时动作（F2-15）。
///
/// 每次 [schedule] 的 Timer 都被记着，所以页面 `dispose` 时能全部 cancel；
/// 到期执行前再问一次 `isAlive`，避免页面已关还去写它的控制器。
class DelayedAction {
  DelayedAction(this.delay);

  final Duration delay;
  final Set<Timer> _pending = <Timer>{};

  /// 还在等执行的个数（单测用来钉「执行完必从队列摘除」）。
  int get pendingCount => _pending.length;

  void schedule(VoidCallback action, {required bool Function() isAlive}) {
    late final Timer timer;
    timer = Timer(delay, () {
      _pending.remove(timer);
      if (!isAlive()) return;
      action();
    });
    _pending.add(timer);
  }

  void cancelAll() {
    for (final timer in _pending) {
      timer.cancel();
    }
    _pending.clear();
  }
}

class MinePage extends StatefulWidget {
  const MinePage({super.key, this.showBackBtn = false});

  final bool showBackBtn;

  @override
  State<MinePage> createState() => _MediaPageState();
}

class _MediaPageState extends CommonPageState<MinePage>
    with AutomaticKeepAliveClientMixin {
  final MineController controller = Get.putOrFind(MineController.new);
  late final MainController _mainController = Get.find<MainController>();
  late ThemeData theme;

  @override
  bool get wantKeepAlive => true;

  bool get checkPage =>
      _mainController.navigationBars[0] != NavigationBarType.mine &&
      _mainController.selectedIndex.value == 0;

  @override
  bool onNotificationType1(UserScrollNotification notification) {
    if (checkPage) {
      return false;
    }
    return super.onNotificationType1(notification);
  }

  @override
  bool onNotificationType2(ScrollNotification notification) {
    if (checkPage) {
      return false;
    }
    return super.onNotificationType2(notification);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    theme = Theme.of(context);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final secondary = theme.colorScheme.secondary;
    return Column(
      children: [
        Padding(
          padding: const .symmetric(vertical: 10),
          child: _buildHeaderActions,
        ),
        Expanded(
          child: Material(
            type: .transparency,
            child: refreshIndicator(
              onRefresh: controller.onRefresh,
              child: onBuild(
                ListView(
                  padding: const .only(bottom: 150),
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    _buildUserInfo(theme, secondary),
                    _buildActions(secondary),
                    for (final tab in controller.mineTabs)
                      switch (tab) {
                        .favorite => Obx(_buildFav),
                        .history => Obx(_buildHistory),
                        .later => Obx(_buildLater),
                        .sub => Obx(_buildSub),
                      },
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildActions(Color primary) {
    return Row(
      mainAxisAlignment: .spaceEvenly,
      children: controller.list
          .map(
            (e) => Flexible(
              child: InkWell(
                onTap: e.onTap,
                borderRadius: Style.mdRadius,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 80),
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: Column(
                      spacing: 6,
                      mainAxisSize: .min,
                      mainAxisAlignment: .center,
                      children: [
                        Icon(e.icon, color: primary),
                        Text(
                          e.title,
                          style: const TextStyle(fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          )
          .toList(),
    );
  }

  Widget get _buildHeaderActions {
    return Obx(() {
      final anonymity = MineController.anonymity.value;
      return PlayerBar(
        left: widget.showBackBtn
            ? const Padding(
                padding: EdgeInsets.only(left: 8),
                child: BackButton(),
              )
            : const SizedBox.shrink(),
        right: MineHeaderActions(
          showBackBtn: widget.showBackBtn,
          // 「消息」带未读角标，是 IconButton 形态，不能当菜单行的图标，
          // 因此作为常驻入口不参与压缩。
          pinned: _mainController.hasHome ? null : msgBadge(_mainController),
          actions: [
            if (!_mainController.hasHome)
              MineHeaderAction(
                icon: const Icon(Icons.search),
                tooltip: '搜索',
                onPressed: () => Get.toNamed('/search'),
              ),
            if (GStorage.reply != null)
              MineHeaderAction(
                icon: const Icon(Icons.message_outlined),
                tooltip: '评论记录',
                onPressed: () => Get.toNamed('/myReply'),
              ),
            MineHeaderAction(
              icon: anonymity
                  ? const Icon(MdiIcons.incognito)
                  : const Icon(MdiIcons.incognitoOff),
              tooltip: "${anonymity ? '退出' : '进入'}无痕模式",
              onPressed: MineController.onChangeAnonymity,
            ),
            MineHeaderAction(
              icon: const Icon(Icons.switch_account_outlined),
              tooltip: '切换账号',
              onPressed: () => LoginPageController.switchAccountDialog(context),
            ),
            MineHeaderAction(
              icon: controller.themeType.value.icon,
              tooltip: '切换至${controller.nextThemeType.label}主题',
              onPressed: controller.onChangeTheme,
            ),
            MineHeaderAction(
              icon: const Icon(Icons.settings_outlined),
              tooltip: '设置',
              onPressed: () =>
                  Get.toNamed('/setting', preventDuplicates: false),
            ),
          ],
        ),
      );
    });
  }

  Widget _buildUserInfo(ThemeData theme, Color secondary) {
    final style = TextStyle(
      fontSize: theme.textTheme.titleMedium!.fontSize,
      fontWeight: FontWeight.bold,
    );
    final labelStyle = theme.textTheme.labelMedium!.copyWith(
      color: theme.colorScheme.outline,
    );
    final coinLabelStyle = TextStyle(
      fontSize: theme.textTheme.labelMedium!.fontSize,
      color: theme.colorScheme.outline,
    );
    final coinValStyle = TextStyle(
      fontSize: theme.textTheme.labelMedium!.fontSize,
      fontWeight: FontWeight.bold,
      color: secondary,
    );
    return Obx(() {
      final userInfo = controller.userInfo.value;
      final levelInfo = userInfo.levelInfo;
      final hasLevel = levelInfo != null;
      final isVip = userInfo.vipStatus != null && userInfo.vipStatus! > 0;
      final userStat = controller.userStat.value;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            behavior: .opaque,
            onTap: controller.onLogin,
            onLongPress: () {
              Feedback.forLongPress(context);
              controller.onLogin(true);
            },
            onSecondaryTap: PlatformUtils.isMobile
                ? null
                : () => controller.onLogin(true),
            child: Row(
              mainAxisSize: .min,
              children: [
                const SizedBox(width: 20),
                userInfo.face != null
                    ? Stack(
                        clipBehavior: .none,
                        children: [
                          NetworkImgLayer(
                            src: userInfo.face,
                            type: .avatar,
                            width: 55,
                            height: 55,
                          ),
                          if (isVip)
                            Positioned(
                              right: -1,
                              bottom: -2,
                              child: SvgPicture.asset(
                                Assets.vipIcon,
                                height: 19,
                                semanticsLabel: "大会员",
                              ),
                            ),
                        ],
                      )
                    : ClipOval(
                        child: Image.asset(
                          width: 55,
                          height: 55,
                          cacheHeight: 55.cacheSize(context),
                          Assets.avatarPlaceHolder,
                          semanticLabel: "默认头像",
                        ),
                      ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    mainAxisSize: .min,
                    mainAxisAlignment: .center,
                    crossAxisAlignment: .start,
                    children: [
                      Row(
                        spacing: 6,
                        children: [
                          Flexible(
                            child: Text(
                              userInfo.uname ?? '点击登录',
                              style: theme.textTheme.titleMedium!.copyWith(
                                height: 1,
                                color: isVip && userInfo.vipType == 2
                                    ? theme.colorScheme.vipColor
                                    : null,
                              ),
                              maxLines: 1,
                              overflow: .ellipsis,
                            ),
                          ),
                          BiliUtils.levelPicture(
                            levelInfo?.currentLevel ?? 0,
                            isSeniorMember: userInfo.isSeniorMember == 1,
                            height: 10,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: '硬币 ',
                              style: coinLabelStyle,
                            ),
                            TextSpan(
                              text: userInfo.money?.toString() ?? '-',
                              style: coinValStyle,
                            ),
                            TextSpan(
                              text: "      经验 ",
                              style: coinLabelStyle,
                            ),
                            TextSpan(
                              text: levelInfo?.currentExp?.toString() ?? '-',
                              style: coinValStyle,
                            ),
                            TextSpan(
                              text: "/${levelInfo?.nextExp ?? '-'}",
                              style: coinLabelStyle,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 4),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 225),
                        child: LinearProgressIndicator(
                          minHeight: 2.25,
                          value: hasLevel
                              ? levelInfo.currentExp! / levelInfo.nextExp!
                              : 0,
                          backgroundColor: theme.colorScheme.outline.withValues(
                            alpha: 0.4,
                          ),
                          valueColor: AlwaysStoppedAnimation<Color>(secondary),
                          stopIndicatorColor: Colors.transparent,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 20),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: .spaceEvenly,
            children: [
              _btn(
                count: userStat.dynamicCount,
                countStyle: style,
                name: '动态',
                labelStyle: labelStyle,
                onTap: () => controller.push('memberDynamics'),
              ),
              _btn(
                count: userStat.following,
                countStyle: style,
                name: '关注',
                labelStyle: labelStyle,
                onTap: () => controller.push('follow'),
              ),
              _btn(
                count: userStat.follower,
                countStyle: style,
                name: '粉丝',
                labelStyle: labelStyle,
                onTap: () => controller.push('fan'),
              ),
            ],
          ),
        ],
      );
    });
  }

  Widget _btn({
    required int? count,
    required TextStyle countStyle,
    required String name,
    required TextStyle? labelStyle,
    required VoidCallback onTap,
  }) {
    return Flexible(
      child: InkWell(
        onTap: onTap,
        borderRadius: Style.mdRadius,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 80),
          child: AspectRatio(
            aspectRatio: 1,
            child: Column(
              spacing: 4,
              mainAxisSize: .min,
              mainAxisAlignment: .center,
              children: [
                Text(
                  count?.toString() ?? '-',
                  style: countStyle,
                ),
                Text(
                  name,
                  style: labelStyle,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 延时刷新：跳转返回后再刷（等被 push 的页先完成 pop 动画）。
  /// GetX 不会替我们取消这些 Timer，页面关了再触发就是写已关闭的控制器，
  /// 所以统一交给 [DelayedAction]：dispose 全部 cancel，执行前再判存活（F2-15）。
  final _autoRefreshQueue = DelayedAction(const Duration(milliseconds: 150));

  void _autoRefresh(MineRefreshMixin tabCtr) => _autoRefreshQueue.schedule(
    () => tabCtr.onRefresh(isManual: false),
    isAlive: () => mounted,
  );

  @override
  void dispose() {
    _autoRefreshQueue.cancelAll();
    super.dispose();
  }

  Widget _buildFav() {
    return _buildTab(
      .favorite,
      controller.favCtr!,
      itemBuilder: (element) => FavFolderItem(
        item: element,
        onPop: () => _autoRefresh(controller.favCtr!),
      ),
      onPushDetail: () => Get.toNamed(
        '/fav',
      )?.whenComplete(() => _autoRefresh(controller.favCtr!)),
    );
  }

  Widget _buildHistory() {
    return _buildTab(
      .history,
      controller.historyCtr!,
      itemBuilder: (element) => MineHistoryItem(
        item: element,
        onPop: () => _autoRefresh(controller.historyCtr!),
      ),
      onPushDetail: () => Get.toNamed(
        '/history',
      )?.whenComplete(() => _autoRefresh(controller.historyCtr!)),
    );
  }

  Widget _buildLater() {
    return _buildTab(
      .later,
      controller.laterCtr!,
      itemBuilder: (element) => MineLaterItem(
        item: element,
        onPop: () => _autoRefresh(controller.laterCtr!),
      ),
      onPushDetail: () => Get.toNamed(
        '/later',
      )?.whenComplete(() => _autoRefresh(controller.laterCtr!)),
    );
  }

  Widget _buildSub() {
    return _buildTab(
      .sub,
      controller.subCtr!,
      itemBuilder: (element) => MineSubItem(
        item: element,
        onPop: () => _autoRefresh(controller.subCtr!),
      ),
      onPushDetail: () => Get.toNamed(
        '/subscription',
      )?.whenComplete(() => _autoRefresh(controller.subCtr!)),
    );
  }

  Widget _buildTab<R, T>(
    MineTabType tab,
    MineRefreshMixin<R, T> tabCtr, {
    required Widget Function(T element) itemBuilder,
    required VoidCallback onPushDetail,
  }) {
    final Widget child;
    switch (tabCtr.loadingState.value) {
      case Loading():
        return const SizedBox.shrink();
      case Success(:final response):
        if (response == null || response.isEmpty) {
          return const SizedBox.shrink();
        }
        child = SizedBox(
          height: 180,
          child: ListView.separated(
            itemCount: response.length,
            controller: tabCtr.scrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const .only(left: 20, top: 10, right: 20),
            itemBuilder: (context, index) {
              if (index == response.length - 1) {
                tabCtr.onLoadMore();
              }
              return SizedBox(width: 180, child: itemBuilder(response[index]));
            },
            scrollDirection: .horizontal,
            separatorBuilder: (_, _) => const SizedBox(width: 14),
          ),
        );
      case Error(:final errMsg):
        if (errMsg == null) return const SizedBox.shrink();
        child = SizedBox(
          height: 160,
          child: Center(child: Text(errMsg, textAlign: .center)),
        );
    }
    final secondary = theme.colorScheme.secondary;
    return Column(
      children: [
        Divider(
          height: 20,
          color: theme.colorScheme.outline.withValues(alpha: 0.1),
        ),
        ListTile(
          dense: true,
          onTap: onPushDetail,
          title: Padding(
            padding: const EdgeInsets.only(left: 10),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '${tab.label}  ',
                    style: const TextStyle(fontSize: 16, fontWeight: .bold),
                  ),
                  if (tabCtr.count != null)
                    TextSpan(
                      text: '${tabCtr.count}  ',
                      style: TextStyle(color: secondary),
                    ),
                  WidgetSpan(
                    child: Icon(
                      Icons.arrow_forward_ios,
                      size: 18,
                      color: secondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          trailing: IconButton(
            tooltip: '刷新',
            onPressed: tabCtr.onRefresh,
            icon: const Icon(Icons.refresh, size: 20),
          ),
        ),
        child,
      ],
    );
  }
}

/// 我的页 AppBar 入口项。[icon] 只做装饰（不带交互），以便同时用于地板与
/// 「更多」菜单行。
class MineHeaderAction {
  const MineHeaderAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final Widget icon;
  final String tooltip;
  final VoidCallback onPressed;
}

/// 我的页 AppBar 右侧入口（UIAUDIT-B B10）。
///
/// 上游未登录态 7 个 IconButton：7×38 + 6×5 + 尾部 16 + 左侧 BackButton 56
/// = 368 dp > 360 dp；`PlayerBar` 把 right 槽位整体缩放（0.978×）而不是
/// 裁切，触点随之缩小。300 dp 机在任意界面缩放下布局宽都是 300 dp（方案 A
/// 起 uiScale 不进布局），溢出更多。
///
/// 收敛做法：入口统一读 [AppMetrics]，相邻中心距由
/// [AppMetrics.gapForCenterDistance] 保证 ≥44 dp，并按有效宽算出能直出的
/// 个数，放不下的收进「更多」菜单（不横向滚动）。360 dp 常规档下 6×(36+8)
/// + 36 = 300 dp，加左侧 56 dp 预算仍装得下 7 个入口，因此只有更窄的档才会
/// 收编（详见 `build` 内的预算注释）。
class MineHeaderActions extends StatelessWidget {
  const MineHeaderActions({
    super.key,
    required this.pinned,
    required this.actions,
    this.showBackBtn = false,
  });

  /// 常驻入口（不参与压缩）：未读角标入口是 IconButton 形态，不适合做
  /// 菜单行图标，只能常驻。
  final Widget? pinned;

  /// 可压缩入口，按顺序优先直出。
  final List<MineHeaderAction> actions;

  /// `PlayerBar` 左侧是否带 BackButton（占位计入预算）。
  final bool showBackBtn;

  @override
  Widget build(BuildContext context) {
    final buttonWidth = AppMetrics.iconButton(context);
    final gap = AppMetrics.gapForCenterDistance(context);
    // 远端留白取最小间距 4 dp：360 dp 常规档下 7 个入口要
    // 6×(36+8) + 36 = 300 dp，左侧 BackButton 预算 56 dp，合计 356 dp，只剩
    // 4 dp。留白再大 1 dp，360 dp 就必然把一项收进「更多」（B10 残余）。
    final tail = AppMetrics.spaceXs(context);
    // PlayerBar 的 right 槽位按无界宽度布局（超宽时整体缩放），拿不到真实
    // 约束，所以用 MediaQuery 的硬件逻辑宽（方案 A 起不再除以 uiScale）当预算。
    final avail =
        MediaQuery.sizeOf(context).width -
        (showBackBtn ? AppMetrics.targetMin + AppMetrics.spaceS(context) : 0);

    // 直出个数：direct + （装不下时占一个槽位的「更多」）。常驻入口与直出
    // 入口同宽同距，算作同一个槽位序列的一项。
    double widthOf(int direct) {
      final slots = direct + (direct < actions.length ? 1 : 0);
      final items = slots + (pinned != null ? 1 : 0);
      if (items == 0) return tail;
      return tail + items * buttonWidth + (items - 1) * gap;
    }

    var direct = actions.length;
    while (direct > 0 && widthOf(direct) > avail) {
      direct--;
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (pinned != null) ...[
          SizedBox(
            width: buttonWidth,
            height: AppMetrics.targetMin,
            // 槽位收到 token 宽后，IconButton 自带的 8 dp padding 会把图标
            // 从 24 dp 锤到 20 dp；主题级去 padding 让常驻入口与兄弟入口
            // 同几何，图标尺寸保持现状。
            child: IconButtonTheme(
              data: const IconButtonThemeData(
                style: ButtonStyle(
                  padding: WidgetStatePropertyAll(EdgeInsets.zero),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
              child: pinned!,
            ),
          ),
          SizedBox(width: gap),
        ],
        for (var i = 0; i < direct; i++) ...[
          if (i > 0) SizedBox(width: gap),
          _buildButton(context, actions[i]),
        ],
        if (direct < actions.length) ...[
          if (direct > 0) SizedBox(width: gap),
          _buildMoreButton(context, actions.sublist(direct)),
        ],
        SizedBox(width: tail),
      ],
    );
  }

  Widget _buildButton(BuildContext context, MineHeaderAction action) {
    return SizedBox(
      width: AppMetrics.iconButton(context),
      height: AppMetrics.targetMin,
      child: IconButton(
        tooltip: action.tooltip,
        onPressed: action.onPressed,
        iconSize: AppMetrics.iconM(context),
        style: IconButton.styleFrom(
          padding: EdgeInsets.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        icon: action.icon,
      ),
    );
  }

  Widget _buildMoreButton(
    BuildContext context,
    List<MineHeaderAction> hidden,
  ) {
    return SizedBox(
      width: AppMetrics.iconButton(context),
      height: AppMetrics.targetMin,
      child: PopupMenuButton<int>(
        tooltip: '更多',
        padding: EdgeInsets.zero,
        icon: Icon(Icons.more_horiz, size: AppMetrics.iconM(context)),
        onSelected: (index) => hidden[index].onPressed(),
        itemBuilder: (context) => [
          for (var i = 0; i < hidden.length; i++)
            PopupMenuItem<int>(
              value: i,
              height: AppMetrics.targetMin,
              child: Row(
                spacing: AppMetrics.spaceS(context),
                children: [
                  hidden[i].icon,
                  Text(hidden[i].tooltip),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
