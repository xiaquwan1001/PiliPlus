import 'package:piliplusplus/common/skeleton/msg_feed_top.dart';
import 'package:piliplusplus/common/sliver_single_child_delegate.dart';
import 'package:piliplusplus/common/widgets/dialog/dialog.dart';
import 'package:piliplusplus/common/widgets/dialog/simple_dialog_option.dart';
import 'package:piliplusplus/common/widgets/flutter/list_tile.dart';
import 'package:piliplusplus/common/widgets/flutter/refresh_indicator.dart';
import 'package:piliplusplus/common/widgets/image/network_img_layer.dart';
import 'package:piliplusplus/common/widgets/loading_widget/http_error.dart';
import 'package:piliplusplus/common/widgets/pair.dart';
import 'package:piliplusplus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:piliplusplus/grpc/bilibili/app/im/v1.pbenum.dart'
    show IMSettingType;
import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/models/common/image_type.dart';
import 'package:piliplusplus/models_new/msg/msg_like/item.dart';
import 'package:piliplusplus/pages/msg_feed_top/like_me/controller.dart';
import 'package:piliplusplus/pages/whisper_settings/view.dart';
import 'package:piliplusplus/utils/app_scheme.dart';
import 'package:piliplusplus/utils/date_utils.dart';
import 'package:piliplusplus/utils/platform_utils.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart' hide ListTile;

class LikeMePage extends StatefulWidget {
  const LikeMePage({super.key});

  @override
  State<LikeMePage> createState() => _LikeMePageState();
}

class _LikeMePageState extends State<LikeMePage> {
  final LikeMeController _likeMeController = Get.put(LikeMeController());
  final ScrollController _scrollController = ScrollController();

  /// 距列表底部多远开始预取。
  static const double _loadMoreExtent = 300;

  /// 上一次为「内容填不满视口」安排补拉的条目总数：内容不变就不重复安排，
  /// 避免同一页反复空转。
  int _shortContentNudgeCount = -1;

  @override
  void initState() {
    super.initState();
    // 触发点必须在 build 之外：写在 itemBuilder 里时，任意一次重建（列表项
    // 的 loadingState.refresh、父级 Obx、主题切换）都会再发一条同 cursor 的
    // 请求，响应回来后同一页被 insertAll 两遍（F2-03）。
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (position.pixels >= position.maxScrollExtent - _loadMoreExtent) {
      _likeMeController.onLoadMore();
    }
  }

  /// 内容不足一屏时没有任何滚动事件，首帧后补一次预取；以条目总数为键保持
  /// 幂等（同一内容只安排一次）。
  void _scheduleShortContentLoadMore(int itemCount) {
    if (itemCount == _shortContentNudgeCount) return;
    _shortContentNudgeCount = itemCount;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final position = _scrollController.position;
      if (!position.hasContentDimensions || position.maxScrollExtent > 0) {
        return;
      }
      _likeMeController.onLoadMore();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SimpleScaffold(
      appBar: AppBar(
        title: const Text('收到的赞'),
        actions: [
          IconButton(
            onPressed: () => Get.to(
              const WhisperSettingsPage(
                imSettingType: IMSettingType.SETTING_TYPE_OLD_RECEIVE_LIKE,
              ),
            ),
            icon: Icon(
              size: 20,
              Icons.settings,
              color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.8),
            ),
          ),
          const SizedBox(width: 10),
        ],
      ),
      body: refreshIndicator(
        onRefresh: _likeMeController.onRefresh,
        child: CustomScrollView(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.viewPaddingOf(context).bottom + 100,
              ),
              sliver: Obx(
                () => _buildBody(theme, _likeMeController.loadingState.value),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(ThemeData theme, LoadingState loadingState) {
    switch (loadingState) {
      case Loading():
        return const SliverPrototypeExtentList(
          prototypeItem: MsgFeedTopSkeleton(),
          delegate: SliverSingleChildDelegate(
            count: 12,
            child: MsgFeedTopSkeleton(),
          ),
        );
      case Success(:final response):
        final divider = Divider(
          indent: 72,
          endIndent: 20,
          height: 6,
          color: Colors.grey.withValues(alpha: 0.1),
        );
        return Builder(
          builder: (context) {
            Pair<List<MsgLikeItem>, List<MsgLikeItem>> pair = response;
            List<MsgLikeItem> latest = pair.first;
            List<MsgLikeItem> total = pair.second;
            if (latest.isNotEmpty || total.isNotEmpty) {
              _scheduleShortContentLoadMore(latest.length + total.length);
              return SliverMainAxisGroup(
                slivers: [
                  if (latest.isNotEmpty) ...[
                    _buildHeader(theme, '最新'),
                    SliverList.separated(
                      itemBuilder: (context, index) =>
                          _buildItem(theme, latest[index], (id) {
                            _likeMeController.onRemove(id, index, true);
                          }),
                      itemCount: latest.length,
                      separatorBuilder: (context, index) => divider,
                    ),
                  ],
                  if (total.isNotEmpty) ...[
                    _buildHeader(theme, '累计'),
                    SliverList.separated(
                      itemBuilder: (context, index) =>
                          _buildItem(theme, total[index], (id) {
                            _likeMeController.onRemove(id, index, false);
                          }),
                      itemCount: total.length,
                      separatorBuilder: (context, index) => divider,
                    ),
                  ],
                ],
              );
            }
            return HttpError(onReload: _likeMeController.onReload);
          },
        );
      case Error(:final errMsg):
        return HttpError(
          errMsg: errMsg,
          onReload: _likeMeController.onReload,
        );
    }
  }

  Widget _buildHeader(ThemeData theme, String title) {
    return SliverSafeArea(
      top: false,
      bottom: false,
      sliver: SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(left: 16),
          child: Text(
            title,
            style: theme.textTheme.labelLarge!.copyWith(
              color: theme.colorScheme.secondary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildItem(
    ThemeData theme,
    MsgLikeItem item,
    ValueChanged<int?> onRemove,
  ) {
    final firstUser = item.users!.first;
    Widget avatar;
    if (item.users!.length == 1) {
      avatar = GestureDetector(
        onTap: () => Get.toNamed('/member?mid=${firstUser.mid}'),
        child: NetworkImgLayer(
          width: 45,
          height: 45,
          type: ImageType.avatar,
          src: firstUser.avatar,
        ),
      );
    } else {
      avatar = SizedBox(
        width: 45,
        height: 45,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            for (var j = 0; j < item.users!.length && j < 4; j++) ...[
              Positioned(
                left: 15.0 * (j % 2),
                top: 15.0 * (j ~/ 2),
                child: NetworkImgLayer(
                  width: 30,
                  height: 30,
                  type: ImageType.avatar,
                  src: item.users![j].avatar,
                ),
              ),
            ],
          ],
        ),
      );
    }
    void onLongPress() => showDialog(
      context: context,
      builder: (context) {
        final isNotice = item.noticeState == 0;
        return SimpleDialog(
          clipBehavior: Clip.hardEdge,
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
          children: [
            DialogOption(
              onPressed: () {
                Get.back();
                showConfirmDialog(
                  context: context,
                  title: const Text('删除'),
                  content: const Text('该条通知删除后，当有新点赞时会重新出现在列表，是否继续？'),
                  onConfirm: () => onRemove(item.id),
                );
              },
              child: const Text('删除', style: TextStyle(fontSize: 14)),
            ),
            DialogOption(
              onPressed: () {
                Get.back();
                if (isNotice) {
                  showConfirmDialog(
                    context: context,
                    title: const Text('不再通知'),
                    content: const Text('这条内容的点赞将不再通知，但仍可在列表内查看，是否继续？'),
                    onConfirm: () =>
                        _likeMeController.onSetNotice(item, isNotice),
                  );
                } else {
                  _likeMeController.onSetNotice(item, isNotice);
                }
              },
              child: Text(
                isNotice ? '不再通知' : '接收通知',
                style: const TextStyle(fontSize: 14),
              ),
            ),
          ],
        );
      },
    );
    return ListTile(
      safeArea: true,
      onTap: () {
        String? nativeUri = item.item?.nativeUri;
        bool isInvalid =
            nativeUri == null || nativeUri.isEmpty || nativeUri.startsWith('?');
        if (item.counts! > 1) {
          Get.toNamed(
            'msgLikeDetail',
            arguments: {
              'id': item.id!.toString(),
              if (!isInvalid) 'uri': nativeUri,
              'counts': item.counts,
            },
          );
          return;
        }
        if (isInvalid) {
          return;
        }
        PiliScheme.routePushFromUrl(nativeUri);
      },
      onLongPress: onLongPress,
      onSecondaryTap: PlatformUtils.isMobile ? null : onLongPress,
      leading: avatar,
      title: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: firstUser.nickname,
              style: theme.textTheme.titleSmall!.copyWith(
                height: 1.5,
                color: theme.colorScheme.primary,
              ),
            ),
            if (item.counts! > 1)
              TextSpan(
                text: ' 等${item.counts}人',
                style: theme.textTheme.titleSmall!.copyWith(
                  fontSize: 12,
                  height: 1.5,
                ),
              ),
            TextSpan(
              text: ' 赞了我的${item.item?.business}',
              style: theme.textTheme.titleSmall!.copyWith(
                height: 1.5,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (item.item?.title?.isNotEmpty == true) ...[
            const SizedBox(height: 4),
            Text(
              item.item!.title!,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium!.copyWith(
                color: theme.colorScheme.outline,
                height: 1.5,
              ),
            ),
          ],
          const SizedBox(height: 4),
          Text(
            DateFormatUtils.dateFormat(item.likeTime),
            style: theme.textTheme.bodyMedium!.copyWith(
              fontSize: 13,
              color: theme.colorScheme.outline,
            ),
          ),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (item.item?.image?.isNotEmpty == true)
            NetworkImgLayer(
              width: 45,
              height: 45,
              src: item.item!.image,
              borderRadius: const BorderRadius.all(Radius.circular(8)),
            ),
          if (item.noticeState == 1) ...[
            if (item.item?.image?.isNotEmpty == true) const SizedBox(width: 4),
            Icon(
              size: 18,
              Icons.notifications_off,
              color: theme.colorScheme.outline,
            ),
          ],
        ],
      ),
    );
  }
}
