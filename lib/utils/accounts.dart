import 'package:piliplusplus/http/init.dart';
import 'package:piliplusplus/models/common/account_type.dart';
import 'package:piliplusplus/pages/mine/controller.dart';
import 'package:piliplusplus/utils/accounts/account.dart';
import 'package:piliplusplus/utils/login_utils.dart';
import 'package:piliplusplus/utils/storage_pref.dart';
import 'package:hive_ce/hive.dart';

abstract final class Accounts {
  static late final Box<LoginAccount> account;
  static final List<Account> accountMode = List.filled(
    AccountType.values.length,
    AnonymousAccount(),
  );

  /// 账号槽位代数：由各槽位**当前实例身份**派生，任一槽位被换掉（含 `mine` 页「仅本次
  /// 无痕」这类直接写 [accountMode] 的路径）都会变。
  ///
  /// 只用于判断「从槽位派生出来的一次性快照」是否过期（见 `HistoryBaseController.pauseStatus`
  /// 与 `test/utils/accounts/accounts_revision_test.dart` 的 grep 型 lint），不做通知：
  /// 页面里需要跟账号走的取值一律现取（`Account get account => Accounts.main;`）。
  static int get revision => Object.hashAll(accountMode.map(identityHashCode));

  static bool get isMainVip => Pref.userInfoCache?.vipStatus == 1;
  static bool get isVideoVip => main == video ? isMainVip : true;
  static Account get main => accountMode[AccountType.main.index];
  static Account get video => accountMode[AccountType.video.index];
  static Account get heartbeat => accountMode[AccountType.heartbeat.index];
  static Account get history {
    final heartbeat = Accounts.heartbeat;
    if (heartbeat is AnonymousAccount) {
      return Accounts.main;
    }
    return heartbeat;
  }
  // static set main(Account account) => set(AccountType.main, account);

  static Future<void> init() async {
    account = await Hive.openBox(
      'account',
      compactionStrategy: (int entries, int deletedEntries) {
        return deletedEntries > 2;
      },
    );
  }

  static Future<void> refresh() {
    // 先全量重置再回填：box 里已经删掉的账号不能继续占着槽位（否则删号后进程内
    // 一直是旧登录态），未登记的槽位也必须回到匿名单例。
    accountMode.fillRange(
      0,
      AccountType.values.length,
      AnonymousAccount(),
    );
    for (final a in account.values) {
      for (final t in a.type) {
        accountMode[t.index] = a;
      }
    }
    return Future.wait(
      (accountMode.toSet()..removeWhere((i) => i.activated)).map(
        Request.buvidActive,
      ),
    );
  }

  static Future<void> clear() async {
    await account.clear();
    for (int i = 0; i < AccountType.values.length; i++) {
      accountMode[i] = AnonymousAccount();
    }
    // clear() 要的是全量重置语义：换 buvid + 换 fawkes，不是单纯的「删掉当前匿名账号」
    await AnonymousAccount().resetGlobalState();
    Request.buvidActive(AnonymousAccount());
  }

  static Future<void> deleteAll(Set<Account> accounts) async {
    final isLoginMain = Accounts.main.isLogin;
    for (int i = 0; i < AccountType.values.length; i++) {
      if (accounts.contains(accountMode[i])) {
        accountMode[i] = AnonymousAccount();
      }
    }
    await Future.wait(accounts.map((i) => i.delete()));
    if (isLoginMain && !Accounts.main.isLogin) {
      await LoginUtils.onLogoutMain();
    }
  }

  static Future<void> set(AccountType key, Account account) async {
    final oldAccount = accountMode[key.index];
    // 槽位归属只记在登录账号上（[LoginAccount.type]）：[AnonymousAccount] 是 factory
    // 单例，几个匿名槽位本来就是同一个实例，往它的 type 写 key 等于把归属写到所有
    // 匿名槽位；它的 type 也因此固定为基类的只读空集。
    if (oldAccount is LoginAccount) oldAccount.type.remove(key);
    accountMode[key.index] = account;
    if (account is LoginAccount) account.type.add(key);
    await Future.wait([?account.onChange(), ?oldAccount.onChange()]);
    if (!account.activated) await Request.buvidActive(account);
    switch (key) {
      case AccountType.main:
        await (account.isLogin
            ? LoginUtils.onLoginMain()
            : LoginUtils.onLogoutMain());
        break;
      case AccountType.heartbeat:
        MineController.anonymity.value = !account.isLogin;
        break;
      default:
        break;
    }
  }

  @pragma("vm:prefer-inline")
  static Account get(AccountType key) {
    return accountMode[key.index];
  }

  static Future<void> importJsonAccount(Map<String, dynamic> json) async {
    final res = json.map(
      (key, value) => MapEntry(key, LoginAccount.fromJson(value)),
    );
    await Accounts.account.putAll(res);
    await Accounts.refresh();
    MineController.anonymity.value = !Accounts.heartbeat.isLogin;
    if (Accounts.main.isLogin) {
      await LoginUtils.onLoginMain();
    }
  }
}
