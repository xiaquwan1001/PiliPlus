// F2-13 / F2-14 / F2-15 / F2-16 的守卫与状态收敛。
//
// 四条各自的可失败点（阴性对照见 REPORT-L-misc）：
// - F2-13 旧建议回包覆盖新输入（代际 + 文本双条件）；
// - F2-14 GetX 关页只调 onClose，`dispose()` 写法的 ticker 永不释放，
//   且重建 TabController 前必须先 dispose 旧的（用**相对位置**断言，不看关键字存在）；
// - F2-15 150ms 延时刷新不 cancel（关页后仍写已关闭控制器）；
// - F2-16 排序后不重置 page/isEnd ⇒「加载更多」被永久挡住。

import 'dart:async';
import 'dart:io';

import 'package:piliplusplus/pages/fav_sort/view.dart' show favSortListReset;
import 'package:piliplusplus/pages/mine/view.dart' show DelayedAction;
import 'package:piliplusplus/pages/search/controller.dart' show shouldApplySuggest;
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('F2-13 搜索建议只认最新一次请求', () {
    bool apply({
      required int responseGen,
      required int currentGen,
      required String query,
      required String currentText,
    }) => shouldApplySuggest(
      responseGen: responseGen,
      currentGen: currentGen,
      query: query,
      currentText: currentText,
    );

    test('最新代际 + 文本一致：写入', () {
      expect(
        apply(responseGen: 3, currentGen: 3, query: 'abc', currentText: 'abc'),
        isTrue,
      );
    });

    test('旧代际（用户又敲了字）：丢弃', () {
      expect(
        apply(responseGen: 2, currentGen: 3, query: 'ab', currentText: 'abc'),
        isFalse,
      );
    });

    test('代际相同但输入被清空/改写：丢弃', () {
      expect(
        apply(responseGen: 3, currentGen: 3, query: 'abc', currentText: ''),
        isFalse,
      );
      expect(
        apply(responseGen: 3, currentGen: 3, query: 'abc', currentText: 'abcd'),
        isFalse,
      );
    });
  });

  group('F2-15 延时刷新可取消', () {
    test('到期执行，且执行后从队列摘除', () async {
      final queue = DelayedAction(const Duration(milliseconds: 10));
      var ran = 0;
      queue.schedule(() => ran++, isAlive: () => true);
      expect(queue.pendingCount, 1);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(ran, 1);
      expect(queue.pendingCount, 0, reason: '执行完必须摘除，否则 pendingCount 只增不减');
    });

    test('cancelAll 之后不再执行（模拟页面 dispose）', () async {
      final queue = DelayedAction(const Duration(milliseconds: 10));
      var ran = 0;
      queue.schedule(() => ran++, isAlive: () => true);
      queue.cancelAll();
      expect(queue.pendingCount, 0);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(ran, 0, reason: '关页后仍触发就是写已关闭的控制器');
    });

    test('存活判据为假时跳过动作（双保险）', () async {
      final queue = DelayedAction(const Duration(milliseconds: 10));
      var ran = 0;
      queue.schedule(() => ran++, isAlive: () => false);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(ran, 0);
      expect(queue.pendingCount, 0);
    });
  });

  group('F2-16 排序后列表状态收敛', () {
    test('回到首页并解除末页封印', () {
      final reset = favSortListReset();
      expect(reset.page, 1);
      expect(reset.isEnd, isFalse);
    });
  });

  group('F2-14 home 的 TabController 释放与重建顺序（源码契约）', () {
    late final String text = File('lib/pages/home/controller.dart')
        .readAsStringSync();

    String blockOf(String signature) {
      final start = text.indexOf(signature);
      expect(start, greaterThanOrEqualTo(0), reason: '找不到 $signature');
      // 取该成员声明后 1200 字符作为窗口，够覆盖一段初始化/清理代码。
      return text.substring(start, (start + 1200).clamp(0, text.length));
    }

    test('setTabConfig 里先 dispose 旧 controller 再赋新值', () {
      final block = blockOf('void setTabConfig');
      final disposeAt = block.indexOf('_tabController?.dispose()');
      final assignAt = block.indexOf('_tabController = TabController(');
      expect(disposeAt, greaterThanOrEqualTo(0), reason: '重建前没有 dispose');
      expect(assignAt, greaterThanOrEqualTo(0));
      expect(disposeAt, lessThan(assignAt), reason: '顺序反了就是每重建一次漏一个 ticker');
    });

    test('释放放在 onClose（GetX 只调它），且真的 dispose', () {
      final block = blockOf('void onClose()');
      expect(block, contains('_tabController?.dispose()'));
      expect(
        text.contains('void dispose() {\n    tabController.dispose();'),
        isFalse,
        reason: '旧的 dispose() 写法在 GetX 下永不执行',
      );
    });
  });
}
