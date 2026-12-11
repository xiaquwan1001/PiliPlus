import 'dart:io';

import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/models/common/later_view_type.dart';
import 'package:PiliPlus/pages/fav_detail/controller.dart';
import 'package:PiliPlus/pages/follow/controller.dart';
import 'package:PiliPlus/pages/history/base_controller.dart';
import 'package:PiliPlus/pages/history_search/controller.dart';
import 'package:PiliPlus/pages/later/controller.dart';
import 'package:PiliPlus/pages/member/controller.dart';
import 'package:PiliPlus/pages/subscription/controller.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';

/// Batch8 L-account / F2-12：切号后 7 个「账号快照点」必须拿到新账号的数据。
///
/// 七个点（原实现都是构造期 `late final`/`final` 快照）：
/// `history/base_controller.dart` `account` + `pauseStatus`、
/// `history_search/controller.dart` `account`、`later/controller.dart` `mid`、
/// `fav_detail/controller.dart` `account`、`subscription/controller.dart` `account`、
/// `member/controller.dart` `account`、`follow/controller.dart` `mid`/`isOwner`。
///
/// 用假 Box + 假 `fetchBuvid`（不真登录、不发请求），直接把控制器摆到切号前后各读一遍。
///
/// 阴性对照（副本里改回旧实现 → 本文件变红）：
/// - 任一处改回 `late final x = Accounts.…`：第一/二/三组对应的 expect 红；
/// - `HistoryBaseController.pauseStatus` 去掉 `Accounts.revision` 判定（回到只取种一次）：
///   第二组「暂停态按新账号 mid 重新取种」红。
void main() {
  late Directory tempDir;

  LoginAccount loginAccount(int mid, Set<AccountType>? type) {
    final account = LoginAccount(
      BiliCookieJar.fromJson({'DedeUserID': '$mid'}),
      'ak-$mid',
      'rf-$mid',
      type,
    )..activated = true; // 已激活 ⇒ refresh() 不会去发 buvid 激活请求
    return account;
  }

  /// 七个快照点依次构造（onInit 不跑：这里只验「取值是不是当前账号」）
  ({
    HistoryBaseController history,
    HistorySearchController historySearch,
    LaterController later,
    FavDetailController fav,
    SubController sub,
    MemberController member,
    FollowController follow,
  })
  buildControllers() => (
    history: HistoryBaseController(),
    historySearch: HistorySearchController(),
    later: LaterController(LaterViewType.all),
    fav: FavDetailController(),
    sub: SubController(),
    member: MemberController(mid: 1),
    follow: FollowController('follow-tag'),
  );

  void expectAllOn(
    ({
      HistoryBaseController history,
      HistorySearchController historySearch,
      LaterController later,
      FavDetailController fav,
      SubController sub,
      MemberController member,
      FollowController follow,
    })
    ctrs,
    Account account,
  ) {
    expect(ctrs.history.account, same(account), reason: 'history account');
    expect(ctrs.historySearch.account, same(account), reason: '历史搜索 account');
    expect(ctrs.later.mid, account.mid, reason: '稍后再看 mid');
    expect(ctrs.fav.account, same(account), reason: '收藏夹 account');
    expect(ctrs.sub.account, same(account), reason: '订阅 account');
    expect(ctrs.member.account, same(account), reason: '空间 account');
    expect(ctrs.follow.mid, account.mid, reason: '关注页 mid');
    expect(ctrs.follow.isOwner, isTrue, reason: '自己的关注页 isOwner');
  }

  setUpAll(() async {
    Get.testMode = true;
    tempDir = await Directory.systemTemp.createTemp('piliplus-l-account-snap-');
    Hive.init(tempDir.path);
    GStorage.regAdapter();
    AnonymousAccount.fetchBuvid = (account) async {};
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
    Accounts.account = await Hive.openBox<LoginAccount>('account');
  });

  setUp(() async {
    await Accounts.account.clear();
    await GStorage.localCache.clear();
    for (int i = 0; i < AccountType.values.length; i++) {
      Accounts.accountMode[i] = AnonymousAccount();
    }
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  test('换主账号（box 换号 + refresh）：7 个快照点全部跟着换', () async {
    final a = loginAccount(100, {AccountType.main, AccountType.heartbeat});
    await Accounts.account.put('100', a);
    await Accounts.refresh();

    final ctrs = buildControllers();
    // 先用旧账号读一遍并「持有」结果，模拟页面已经建好
    expectAllOn(ctrs, a);
    final historyPause = ctrs.history.pauseStatus;

    final b = loginAccount(200, {AccountType.main, AccountType.heartbeat});
    await Accounts.account.delete('100');
    await Accounts.account.put('200', b);
    await Accounts.refresh();

    expectAllOn(ctrs, b);
    expect(
      ctrs.history.pauseStatus,
      isNot(same(historyPause)),
      reason: '换号后暂停态实例应重新取种（按新 mid）',
    );
  });

  test('暂停态按新账号的 mid 取种，不沿用别的账号的值', () async {
    final a = loginAccount(100, {AccountType.main, AccountType.heartbeat});
    await Accounts.account.put('100', a);
    await Accounts.refresh();
    await HistoryPauseStore.save(GStorage.localCache, mid: 100, paused: true);

    final ctr = HistoryBaseController();
    expect(ctr.pauseStatus.value, isTrue, reason: '首屏应读到本账号上次的快照');

    final b = loginAccount(200, {AccountType.main, AccountType.heartbeat});
    await Accounts.account.delete('100');
    await Accounts.account.put('200', b);
    await Accounts.refresh();

    expect(
      ctr.pauseStatus.value,
      isFalse,
      reason: '切到 mid=200 后不能继续显示 mid=100 的暂停态',
    );
  });

  test('只换「记录观看」账号：历史两处拿到新账号，其余不受影响', () async {
    final a = loginAccount(100, {AccountType.main});
    final c = loginAccount(300, {AccountType.heartbeat});
    await Accounts.account.putAll({'100': a, '300': c});
    await Accounts.refresh();

    final ctrs = buildControllers();
    expect(ctrs.history.account, same(c));
    expect(ctrs.historySearch.account, same(c));

    await Accounts.set(AccountType.heartbeat, a);

    expect(
      ctrs.history.account,
      same(a),
      reason: '「记录观看」换成主账号后，历史请求立刻走主账号',
    );
    expect(ctrs.historySearch.account, same(a));
    expect(ctrs.member.account, same(a));
    expect(ctrs.later.mid, 100);
  });
}
