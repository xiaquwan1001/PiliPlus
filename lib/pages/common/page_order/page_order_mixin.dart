import 'package:piliplusplus/pages/common/common_list_controller.dart';

mixin PageOrderMixin<R, T> on CommonListController<R, T> {
  int get ps;
  int get count;

  bool _pageDesc = false;
  bool get pageDesc => _pageDesc;

  @override
  // page++;
  // page = 1;
  set page(int value) {
    if (pageDesc) {
      if (value == 1) {
        super.page = (count / ps).ceil();
      } else {
        super.page--;
      }
    } else {
      super.page = value;
    }
  }

  /// 翻转排序：`_pageDesc` 一变，`page++` 的语义就反向（`set page` 里 -
  /// `super.page--`），所以必须整表重取。`onReload()` 会先 `page = 1`，
  /// 经本 mixin 的 setter 映射成倒序的第 1 页 `ceil(count/ps)`，不会从旧页号
  /// 按反向继续拼接（那是 F2-01 的原始症状）。
  void updatePageOrder(bool value) {
    if (updatePageOrderOnly(value)) return;
    onReload();
  }

  bool updatePageOrderOnly(bool value) {
    if (count == 0) return true;
    _pageDesc = value;
    return false;
  }
}
