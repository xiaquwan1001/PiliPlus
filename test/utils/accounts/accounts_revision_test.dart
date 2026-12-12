import 'dart:io';

import 'package:piliplusplus/models/common/account_type.dart';
import 'package:piliplusplus/utils/accounts.dart';
import 'package:piliplusplus/utils/accounts/account.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// Batch8 L-account：账号槽位代数 + 槽位卫生（B1-14 / B1-15 / F3-09）。
///
/// 用真实 Hive 箱（箱由测试注入）+ 假 `fetchBuvid` 驱动生产代码，不真登录、不发请求。
///
/// 阴性对照（副本里改回旧实现 → 本文件变红）：
/// - `Accounts.refresh()` 去掉开头的全量重置（回到「只覆盖不清场」）：
///   第三组「box 里删掉的账号不再占槽位」红；
/// - `Accounts.set()` 去掉 `is LoginAccount` 判定（回到 `account..type.add(key)`）：
///   第二组「匿名单例的 type 是只读空集」红（往共享集合写 key 抛 UnsupportedError）;
/// - `Account.grpcHeaders` 回到 `late final` 快照：第四组「换 buvid 后 gRPC 身份跟着走」红；
/// - `Accounts.revision` 改成常量：第一组红，`account_snapshot_test.dart` 的暂停态取种也红。
void main() {
  late Directory tempDir;

  LoginAccount loginAccount(int mid, {Set<AccountType>? type}) {
    final account = LoginAccount(
      BiliCookieJar.fromJson({'DedeUserID': '$mid'}),
      'ak-$mid',
      'rf-$mid',
      type,
    )..activated = true; // 已激活 ⇒ refresh()/set() 都不去发 buvid 激活请求
    return account;
  }

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-l-account-rev-');
    Hive.init(tempDir.path);
    GStorage.regAdapter();
    // 必须在第一次 AnonymousAccount() 之前替换：匿名单例的构造函数会真的拉 buvid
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

  group('Accounts.revision', () {
    test('随槽位实例变化：换号变、没换不变、换回原实例回到原值', () {
      final a = loginAccount(100);
      final b = loginAccount(200);

      final before = Accounts.revision;
      expect(
        Accounts.revision,
        before,
        reason: '槽位没动时代数必须稳定，否则快照每次都白刷',
      );

      Accounts.accountMode[AccountType.video.index] = a;
      final withA = Accounts.revision;
      expect(withA, isNot(before));

      Accounts.accountMode[AccountType.video.index] = b;
      expect(Accounts.revision, isNot(withA), reason: '换号必须换代数');

      Accounts.accountMode[AccountType.video.index] = a;
      expect(Accounts.revision, withA, reason: '换回同一实例应还原同一代数');
    });

    test('Accounts.set() 之外直接写槽位（mine 页「仅本次无痕」）也算换号', () {
      final a = loginAccount(100);
      Accounts.accountMode[AccountType.heartbeat.index] = a;
      final withLogin = Accounts.revision;

      Accounts.accountMode[AccountType.heartbeat.index] = AnonymousAccount();
      expect(
        Accounts.revision,
        isNot(withLogin),
        reason: '直接写 accountMode 的路径没有计数器可加，代数必须由槽位实例派生',
      );
    });

    test('Accounts.set() 换槽位后代数变化', () async {
      final a = loginAccount(100, type: {AccountType.main});
      Accounts.accountMode[AccountType.main.index] = a;
      final before = Accounts.revision;

      final b = loginAccount(200);
      await Accounts.set(AccountType.video, b);

      expect(Accounts.video, same(b));
      expect(Accounts.revision, isNot(before));
    });
  });

  group('B1-14 匿名账号的槽位归属', () {
    test('匿名单例的 type 是只读空集，切槽位不会污染它', () async {
      final a = loginAccount(
        100,
        type: {AccountType.main, AccountType.heartbeat},
      );
      Accounts.accountMode[AccountType.main.index] = a;
      Accounts.accountMode[AccountType.heartbeat.index] = a;

      await Accounts.set(AccountType.heartbeat, AnonymousAccount());

      expect(Accounts.heartbeat, same(AnonymousAccount()));
      expect(
        Accounts.heartbeat.type,
        isEmpty,
        reason: '旧实现会把 heartbeat 加进匿名单例的 type 集合（三槽共用同一集合）',
      );
      expect(
        a.type,
        {AccountType.main},
        reason: '摘掉归属只该落在登录账号自己身上',
      );

      await Accounts.set(AccountType.heartbeat, a);
      expect(Accounts.heartbeat, same(a));
      expect(a.type, contains(AccountType.heartbeat));
      expect(AnonymousAccount().type, isEmpty);
    });

    test('往匿名账号的 type 写 key 直接抛：类型上就堵住回退', () {
      expect(
        () => AnonymousAccount().type.add(AccountType.video),
        throwsUnsupportedError,
      );
    });
  });

  group('F3-09 refresh() 全量重置', () {
    test('box 里删掉的账号不再占槽位', () async {
      final a = loginAccount(
        100,
        type: {AccountType.main, AccountType.heartbeat},
      );
      final b = loginAccount(200, type: {AccountType.video});
      await Accounts.account.putAll({'100': a, '200': b});

      await Accounts.refresh();
      expect(Accounts.main, same(a));
      expect(Accounts.history, same(a));
      expect(Accounts.video, same(b));

      await Accounts.account.delete('200');
      await Accounts.refresh();

      expect(
        Accounts.video,
        same(AnonymousAccount()),
        reason: '删号后进程内不能再留着已登录对象（旧实现只覆盖不回填 ⇒ 仍是 b）',
      );
      expect(Accounts.main, same(a));
    });

    test('回填后同一账号可占多槽，历史槽在对端为匿名时回落主账号', () async {
      final a = loginAccount(100, type: {AccountType.main});
      final c = loginAccount(300, type: {AccountType.heartbeat});
      await Accounts.account.putAll({'100': a, '300': c});

      await Accounts.refresh();
      expect(Accounts.history, same(c));

      await Accounts.set(AccountType.heartbeat, AnonymousAccount());
      expect(
        Accounts.history,
        same(a),
        reason: '「记录观看」用匿名账号时历史请求要回落主账号',
      );
    });
  });

  group('B1-15 gRPC 身份头按需派生', () {
    test('换 buvid 后 gRPC 身份跟着走（不再停在构造期快照）', () {
      final a = loginAccount(100)..buvid = 'buvid-1';

      final headers = a.grpcHeaders;
      expect(headers['authorization'], 'identify_v1 ak-100');
      expect(headers['buvid'], 'buvid-1');
      final metadata = headers['x-bili-metadata-bin'];

      a.buvid = 'buvid-2';
      expect(
        a.grpcHeaders['buvid'],
        'buvid-2',
        reason: '旧实现是 late final 快照，只会停在 buvid-1',
      );
      expect(a.grpcHeaders['x-bili-metadata-bin'], isNot(metadata));
    });

    test('匿名账号 resetGlobalState() 换 fawkes 后派生头立刻生效', () async {
      final account = AnonymousAccount();
      final before = account.grpcHeaders['x-bili-fawkes-req-bin'];

      await account.resetGlobalState();

      expect(account.grpcHeaders['x-bili-fawkes-req-bin'], isNot(before));
    });
  });

  group('grep 型 lint', () {
    test('禁止新增「构造期账号快照」字段（late final/final … = Accounts.xxx）', () {
      final offenders = <String>[];
      for (final file in Directory(
        'lib',
      ).listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        final allowed = _accountSnapshotAllowlist[file.path];
        final lines = file.readAsLinesSync();
        for (int i = 0; i < lines.length; i++) {
          if (_accountSnapshot.hasMatch(lines[i]) && allowed == null) {
            offenders.add('${file.path}:${i + 1}: ${lines[i].trim()}');
          }
        }
      }
      expect(
        offenders,
        isEmpty,
        reason:
            '页面里的账号必须现取（`Account get account => Accounts.main;`）或按 '
            'Accounts.revision 失效；构造期快照在切号后仍是旧账号。'
            '确实不能改的存量见 _accountSnapshotAllowlist 的理由。',
      );
    });
  });
}

/// 类字段层的账号快照（缩进两格 = 类体层；方法里的局部 `final mid = …` 不在此列）。
final _accountSnapshot = RegExp(
  r'^  (?:late\s+)?final\s+(?:[A-Za-z_<>?, ]+\s+)?\w+\s*=\s*Accounts\.',
);

/// 存量允许清单：只收本 lane 范围（SCOPE-L-account.txt）之外、或有独立理由的现场。
const _accountSnapshotAllowlist = {
  // Box 句柄，不是账号对象，切号不需要换
  'lib/utils/accounts/account.dart': 'Box<LoginAccount> 句柄',
  // 以下都是「页面/播放器层」的存量快照，属于后续 lane（lib/pages 其它目录）范围，
  // 本 lane 的 SCOPE 不含这些文件；新增同类写法会在这里报红，提醒先修再用。
  'lib/pages/fav/cheese/controller.dart': 'mid 快照，待收编',
  'lib/pages/fav/video/controller.dart': 'account 快照，待收编',
  'lib/pages/member_like_arc/view.dart': 'mid 快照，待收编',
  'lib/pages/dynamics/widgets/vote.dart': 'isLogin 快照，待收编',
  'lib/pages/video/controller.dart': 'video 槽位 isLogin/mid 快照，待收编',
  'lib/pages/video/member/view.dart': 'account 快照，待收编',
  'lib/pages/common/common_intro_controller.dart': 'isLogin 快照，待收编',
  'lib/pages/audio/controller.dart': 'isLogin 快照，待收编',
  'lib/pages/dynamics_topic/controller.dart': 'isLogin 快照，待收编',
  'lib/pages/contact/view.dart': 'mid 快照，待收编',
  'lib/pages/danmaku/controller.dart': 'isLogin 快照，待收编',
  'lib/pages/member_coin_arc/view.dart': 'mid 快照，待收编',
  'lib/pages/setting/view.dart': '「有没有账号」的一次性布尔，待收编',
  'lib/pages/whisper_detail/controller.dart': 'account 快照，待收编',
  'lib/pages/live_area/controller.dart': 'isLogin 快照，待收编',
  'lib/pages/episode_panel/view.dart': 'isVideoVip 快照，待收编',
};
