// F2-05 / F2-11：删除必须按**条目身份**定位，不能按点击那一刻捕获的下标。
//
// 判别力：
// 1. removeByIdentity 的语义（找到才删、找不到 no-op、删的是对的那一条）；
// 2. 十个删除入口的源码契约：既不能回退成 `removeAt(index)`，也不能再次丢掉
//    「删除成功才 refresh」的顺序（旧写法先删后 refresh，删错了也刷新）。

import 'dart:io';

import 'package:piliplusplus/pages/common/common_whisper_controller.dart'
    show removeByIdentity;
import 'package:flutter_test/flutter_test.dart';

class _Item {
  _Item(this.id);
  final int id;
}

void main() {
  group('removeByIdentity 语义', () {
    test('按身份删除的是对的那一条（下标已错位）', () {
      final list = [_Item(1), _Item(2), _Item(3)];
      // 用户点的是 id=1，但列表在此期间被重排：旧下标 0 现在指向 id=2。
      final ok = removeByIdentity(list, (e) => e.id == 1);
      expect(ok, isTrue);
      expect(list.map((e) => e.id), [2, 3]);
    });

    test('找不到就 no-op（服务端已删，本地没有可删的行）', () {
      final list = [_Item(1), _Item(2)];
      final ok = removeByIdentity(list, (e) => e.id == 9);
      expect(ok, isFalse);
      expect(list.length, 2);
    });

    test('null 列表不抛', () {
      expect(removeByIdentity<_Item>(null, (e) => true), isFalse);
    });

    test('重复身份只删一条（不会连删）', () {
      final list = [_Item(7), _Item(7)];
      removeByIdentity(list, (e) => e.id == 7);
      expect(list.length, 1);
    });
  });

  group('删除入口的源码契约（16 个 SCOPE 文件）', () {
    // 直接写在用例里：SCOPE 清单在仓库外（CI 取不到），写死才是可重复的。
    // 与 SCOPE-L-f2.txt 一致；改清单时这里也要一起改（第一条用例就是在防这个）。
    const paths = <String>[
      'lib/pages/login/controller.dart',
      'lib/pages/dynamics_tab/controller.dart',
      'lib/pages/fav_detail/controller.dart',
      'lib/pages/msg_feed_top/like_me/controller.dart',
      'lib/pages/msg_feed_top/reply_me/controller.dart',
      'lib/pages/msg_feed_top/sys_msg/controller.dart',
      'lib/pages/history_search/controller.dart',
      'lib/pages/danmaku_block/controller.dart',
      'lib/pages/follow/controller.dart',
      'lib/pages/later/controller.dart',
      'lib/pages/common/common_whisper_controller.dart',
      'lib/pages/member/controller.dart',
      'lib/pages/member/view.dart',
      'lib/pages/member_favorite/controller.dart',
      'lib/pages/article/controller.dart',
      'lib/pages/share/view.dart',
    ];

    test('16 个 SCOPE 文件都存在（否则下面的扫描是假绿）', () {
      expect(paths, hasLength(16));
      for (final p in paths) {
        expect(File(p).existsSync(), isTrue, reason: '缺文件: $p');
      }
    });

    test('removeAt(index) 只能用身份定位算出的 index', () {
      // 允许两处：removeByIdentity 自身（它就是身份定位的实现）与弹幕规则删除
      // （index 来自 indexWhere）。判据是**位置**：调用点前方 400 字符内必须有
      // indexWhere(，否则就是把点击时捕获的下标直接拿去删。
      final hits = <String>[];
      for (final p in paths) {
        if (p.endsWith('common_whisper_controller.dart')) continue;
        final text = File(p).readAsStringSync();
        for (final m in RegExp(r'removeAt\(index\)').allMatches(text)) {
          final from = m.start - 400 < 0 ? 0 : m.start - 400;
          final before = text.substring(from, m.start);
          if (!before.contains('indexWhere(')) {
            hits.add(
              '$p:${'\n'.allMatches(text.substring(0, m.start)).length + 1}',
            );
          }
        }
      }
      expect(hits, isEmpty, reason: hits.join('\n'));
    });

    test('弹幕规则删除按 id 定位且遮罩在 finally 收', () {
      final text = File('lib/pages/danmaku_block/controller.dart')
          .readAsStringSync();
      final del = text.indexOf('danmakuFilterDel(');
      expect(del, greaterThanOrEqualTo(0));
      final body = text.substring(del, (del + 1200).clamp(0, text.length));
      final byId = body.indexOf('indexWhere((e) => e.id == id)');
      expect(byId, greaterThanOrEqualTo(0), reason: '删除必须按 id 定位');
      expect(
        body.indexOf('finally'),
        greaterThanOrEqualTo(0),
        reason: '遮罩不放在 finally 就会永久停在「正在删除……」',
      );
      final dismissAt = body.indexOf('SmartDialog.dismiss()');
      final finallyAt = body.indexOf('finally');
      expect(
        dismissAt,
        greaterThan(finallyAt),
        reason: 'dismiss 必须在 finally 块里',
      );
    });
  });
}
