import 'package:piliplusplus/common/widgets/reorder_mixin.dart';
import 'package:piliplusplus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:piliplusplus/http/fav.dart';
import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/models_new/fav/fav_detail/media.dart';
import 'package:piliplusplus/pages/fav_detail/controller.dart';
import 'package:piliplusplus/pages/fav_detail/widget/fav_video_card.dart';
import 'package:piliplusplus/utils/extension/iterable_ext.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 排序成功后接管详情页列表（F2-16）。
///
/// 排序是对**整个收藏夹**重排的，详情页本地还抱着旧的 `page`/`isEnd`：
/// `isEnd` 停在 true 就再也没有「加载更多」（永久挡住），`page` 停在末页则
/// 按新序取第 N 页（拼出重复/错位的一段）。所以先回到首页并解除末页封印。
({int page, bool isEnd}) favSortListReset() => (page: 1, isEnd: false);

void applyFavSortResult(
  FavDetailController controller,
  List<FavDetailItemModel> sortedList,
) {
  final reset = favSortListReset();
  controller
    ..page = reset.page
    ..isEnd = reset.isEnd
    ..loadingState.value = Success(sortedList);
}

class FavSortPage extends StatefulWidget {
  const FavSortPage({super.key, required this.favDetailController});

  final FavDetailController favDetailController;

  @override
  State<FavSortPage> createState() => _FavSortPageState();
}

class _FavSortPageState extends State<FavSortPage> with ReorderMixin {
  FavDetailController get _favDetailController => widget.favDetailController;

  late List<FavDetailItemModel> sortList = List<FavDetailItemModel>.from(
    _favDetailController.loadingState.value.dataOrNull ??
        const <FavDetailItemModel>[],
  );
  List<String> sort = <String>[];

  void onLoadMore() {
    if (_favDetailController.isEnd) {
      return;
    }
    _favDetailController.onLoadMore().whenComplete(() {
      try {
        if (_favDetailController.loadingState.value case Success(
          :final response,
        )) {
          sortList.addAll(response!.skip(sortList.length));
          if (mounted) {
            setState(() {});
          }
        }
      } catch (_) {}
    });
  }

  @override
  Widget build(BuildContext context) {
    return SimpleScaffold(
      appBar: AppBar(
        title: Text('排序: ${_favDetailController.folderInfo.value.title}'),
        actions: [
          TextButton(
            onPressed: () {
              if (sort.isEmpty) {
                Get.back();
                return;
              }
              FavHttp.sortFav(
                mediaId: _favDetailController.mediaId,
                sort: sort.join(','),
              ).then((res) {
                if (res.isSuccess) {
                  SmartDialog.showToast('排序完成');
                  applyFavSortResult(_favDetailController, sortList);
                  if (mounted) {
                    Get.back();
                  }
                } else {
                  res.toast();
                }
              });
            },
            child: const Text('完成'),
          ),
          const SizedBox(width: 16),
        ],
      ),
      body: _buildBody,
    );
  }

  void onReorderItem(int oldIndex, int newIndex) {
    final oldItem = sortList[oldIndex];
    final newItem = sortList.getOrNull(
      oldIndex > newIndex ? newIndex - 1 : newIndex, // might be Negative
    );
    sort.add(
      '${newItem == null ? '0:0' : '${newItem.id}:${newItem.type}'}:${oldItem.id}:${oldItem.type}',
    );

    sortList.insert(newIndex, sortList.removeAt(oldIndex));

    setState(() {});
  }

  Widget get _buildBody {
    final child = ReorderableListView.builder(
      onReorderItem: onReorderItem,
      proxyDecorator: proxyDecorator,
      physics: const AlwaysScrollableScrollPhysics(),
      padding:
          MediaQuery.viewPaddingOf(context).copyWith(top: 0) +
          const EdgeInsets.only(bottom: 100),
      itemCount: sortList.length,
      itemBuilder: (context, index) {
        final item = sortList[index];
        return SizedBox(
          key: ValueKey(item.id),
          height: 110,
          child: FavVideoCardH(item: item),
        );
      },
    );
    if (!_favDetailController.isEnd) {
      return NotificationListener<ScrollEndNotification>(
        onNotification: (notification) {
          final metrics = notification.metrics;
          if (metrics.pixels >= metrics.maxScrollExtent - 300) {
            onLoadMore();
          }
          return false;
        },
        child: child,
      );
    }
    return child;
  }
}
