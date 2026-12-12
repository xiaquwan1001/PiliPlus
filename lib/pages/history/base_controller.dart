import 'package:piliplusplus/http/user.dart';
import 'package:piliplusplus/utils/accounts.dart';
import 'package:piliplusplus/utils/accounts/account.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:piliplusplus/utils/storage_key.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class HistoryBaseController extends GetxController {
  /// 每次现取：切「观看历史/主账号」后，清空/暂停发出去的就是新账号
  /// （旧实现的 `final account = Accounts.history` 会一直拿切换前那个）。
  Account get account => Accounts.history;

  RxBool? _pauseStatus;
  int _pauseStatusRevision = -1;

  /// 首屏先用本账号上次的服务端快照，避免闪现别的账号的暂停状态；
  /// [historyStatus] 拉到新值后会覆盖。
  ///
  /// 按 [Accounts.revision] 失效：槽位换了就按新 mid 重新取种，不再沿用别的账号的暂停态。
  RxBool get pauseStatus {
    if (_pauseStatus == null || _pauseStatusRevision != Accounts.revision) {
      _pauseStatusRevision = Accounts.revision;
      _pauseStatus = RxBool(
        HistoryPauseStore.read(GStorage.localCache, mid: account.mid),
      );
    }
    return _pauseStatus!;
  }

  RxBool enableMultiSelect = false.obs;
  RxInt checkedCount = 0.obs;

  // 清空观看历史
  void onClearHistory(BuildContext context, VoidCallback onSuccess) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('提示'),
        content: const Text('啊叻？你要清空历史记录功能吗？'),
        actions: [
          TextButton(
            onPressed: Get.back,
            child: Text(
              '取消',
              style: TextStyle(color: Theme.of(context).colorScheme.outline),
            ),
          ),
          TextButton(
            onPressed: () async {
              Get.back();
              SmartDialog.showLoading(msg: '请求中');
              final res = await UserHttp.clearHistory(account: account);
              SmartDialog.dismiss();
              if (res.isSuccess) {
                SmartDialog.showToast('清空观看历史');
                onSuccess();
              } else {
                res.toast();
              }
            },
            child: const Text('确认清空'),
          ),
        ],
      ),
    );
  }

  // 暂停观看历史
  void onPauseHistory(BuildContext context) {
    final pauseStatus = !this.pauseStatus.value;
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('提示'),
        content: Text(pauseStatus ? '啊叻？你要暂停历史记录功能吗？' : '啊叻？要恢复历史记录功能吗？'),
        actions: [
          TextButton(
            onPressed: Get.back,
            child: Text(
              '取消',
              style: TextStyle(color: Theme.of(context).colorScheme.outline),
            ),
          ),
          TextButton(
            onPressed: () async {
              // 账号按「发起时」钉住：await 期间切号不能把 A 的暂停态写进 B 的键与 UI
              final acc = account;
              SmartDialog.showLoading(msg: '请求中');
              final res = await UserHttp.pauseHistory(
                pauseStatus,
                account: acc,
              );
              SmartDialog.dismiss();
              if (res.isSuccess) {
                SmartDialog.showToast(pauseStatus ? '暂停观看历史' : '恢复观看历史');
                HistoryPauseStore.save(
                  GStorage.localCache,
                  mid: acc.mid,
                  paused: pauseStatus,
                );
                if (identical(account, acc)) {
                  this.pauseStatus.value = pauseStatus;
                }
              } else {
                res.toast();
              }
              Get.back();
            },
            child: Text(pauseStatus ? '确认暂停' : '确认恢复'),
          ),
        ],
      ),
    );
  }
}
