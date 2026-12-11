// F2-04 / F2-06 / F2-07 / F2-08 / F2-09 / F2-10 的源码契约。
//
// 这些都是「异步回来后才发现页面已关」「双击两次发两份请求」「遮罩不放在 finally
// 就永久不消失」类的缺陷，widget 级用例需要大量平台通道打桩，且真断了也只是
// 挂死而不是断言红。这里改用**相对位置**断言（不是关键字存在）：
// 顺序错了 / 闸门丢了 / finally 里不再收遮罩，都会变红（见 REPORT 的阴性对照）。

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 取 [signature] 之后 [span] 个字符作为窗口（够覆盖一段方法体）。
String blockOf(String path, String signature, {int span = 1400}) {
  final text = File(path).readAsStringSync();
  final start = text.indexOf(signature);
  expect(start, greaterThanOrEqualTo(0), reason: '$path 里找不到 $signature');
  return text.substring(start, (start + span).clamp(0, text.length));
}

/// 断言 [needle] 与 [anchor] 都在窗口里，且 [needle] 出现在 [anchor] 之前。
void expectBefore(
  String block,
  String needle,
  String anchor, {
  String? reason,
}) {
  final i = block.indexOf(needle);
  final j = block.indexOf(anchor);
  expect(i, greaterThanOrEqualTo(0), reason: '缺 $needle');
  expect(j, greaterThanOrEqualTo(0), reason: '缺 $anchor');
  expect(i, lessThan(j), reason: reason ?? '$needle 必须出现在 $anchor 之前');
}

void main() {
  test('F2-04 登录二维码：建 1s 轮询前先判 isClosed，回调里也要能退出', () {
    final block = blockOf(
      'lib/pages/login/controller.dart',
      'Future<void> refreshQRCode(',
    );
    expectBefore(
      block,
      'if (isClosed) return;',
      'Timer.periodic(',
      reason: '请求在飞期间页面被关掉后，不该再新建一个没人 cancel 的 Timer',
    );
    // 回调体内部也要有 isClosed 出口（旧写法只有 onClose 能 cancel 当时的字段）。
    final periodicAt = block.indexOf('Timer.periodic(');
    final tail = block.substring(periodicAt);
    expect(tail, contains('isClosed'));
  });

  test('F2-08 article：跳转解析与 fallback 分支 await 后都要判 isClosed', () {
    final block = blockOf('lib/pages/article/controller.dart', 'void onInit()');
    expectBefore(
      block,
      'if (isClosed) return;',
      'Get.putOrFind(',
      reason: '关页后再 putOrFind 就是复活一个永不清理的控制器',
    );
    final fallback = blockOf(
      'lib/pages/article/controller.dart',
      'if (response.fallback?.id != null)',
      span: 400,
    );
    expectBefore(
      fallback,
      'if (isClosed) return false;',
      'init();',
      reason: 'fallback 换 id 后重取前要判存活',
    );
  });

  test('F2-09 share：双击不会群发，遮罩在 finally 收', () {
    final block = blockOf('lib/pages/share/view.dart', 'Future<void> _onSend(');
    expectBefore(
      block,
      'if (_sending) return;',
      'SmartDialog.showLoading()',
      reason: '闸门必须在发请求之前置位',
    );
    final finallyAt = block.indexOf('finally');
    expect(finallyAt, greaterThanOrEqualTo(0), reason: '缺 finally');
    expect(
      block.indexOf('SmartDialog.dismiss()', finallyAt),
      greaterThanOrEqualTo(0),
      reason: 'finally 里必须收遮罩',
    );
  });

  test('F2-10 member 快捷方式：失败有人话文案，遮罩在 finally 收', () {
    final block = blockOf(
      'lib/pages/member/view.dart',
      'Future<void> _createShortcutAndroid(',
      span: 900,
    );
    final finallyAt = block.indexOf('finally');
    expect(finallyAt, greaterThanOrEqualTo(0));
    expect(
      block.indexOf('SmartDialog.dismiss()', finallyAt),
      greaterThanOrEqualTo(0),
    );
    expect(
      block.contains(RegExp(r'showToast\(e\.toString\(\)\)')),
      isFalse,
      reason: '失败不该把原始异常串丢给用户（注释里提到这个词不算）',
    );
    expect(block, contains("showToast('快捷方式创建失败')"));
  });

  test('F2-06 member：刷新沿用当前 Tab，不弹回默认', () {
    final block = blockOf(
      'lib/pages/member/controller.dart',
      'customHandleResponse(',
      span: 4000,
    );
    expectBefore(
      block,
      'final currentIndex = tabController?.index;',
      'tabController = TabController(',
      reason: '重建前要先读旧 index',
    );
    // 旧 controller 必须先 dispose 再赋新值。
    final block2 = blockOf(
      'lib/pages/member/controller.dart',
      'tabController?.dispose();',
      span: 400,
    );
    expectBefore(
      block2,
      'tabController?.dispose();',
      'tabController = TabController(',
    );
  });

  test('F2-07 member_favorite：loadMore 单闸 + 代际 + 成功后才推进页号', () {
    final fav = blockOf(
      'lib/pages/member_favorite/controller.dart',
      'Future<void> userFavFolder(',
      span: 2200,
    );
    expectBefore(fav, 'if (_favLoading) return;', 'Api.userFavFolder');
    expectBefore(fav, 'if (gen != _gen) return;', 'addAll(list)');
    expectBefore(
      fav,
      'addAll(list)',
      'favPage = page + 1;',
      reason: '页号只能在拼接成功后推进（旧写法先 ++ 再 addAll）',
    );

    final sub = blockOf(
      'lib/pages/member_favorite/controller.dart',
      'Future<void> userSubFolder(',
      span: 2200,
    );
    expectBefore(sub, 'if (_subLoading) return;', 'Api.userSubFolder');
    expectBefore(sub, 'addAll(list)', 'subPage = page + 1;');

    final refresh = blockOf(
      'lib/pages/member_favorite/controller.dart',
      'Future<void> onRefresh()',
      span: 400,
    );
    expect(refresh, contains('_gen++;'));
  });
}
