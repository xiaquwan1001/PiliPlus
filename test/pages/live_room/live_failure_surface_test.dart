import 'dart:io';

import 'package:piliplusplus/pages/live_room/view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// F1-04：直播间取流失败时只有一次性对话框，关掉之后 `isLoaded == false`
/// ⇒ `videoPlayerPanel` 落到 `SizedBox.shrink()`，永久黑屏，没有文案也没有重试。
///
/// 修法两半：控制器把失败写进 `plPlayerController.lastPlayerError`（成功清空），
/// 视图在 `isLoaded == false && lastPlayerError != null` 时渲染带「重试」的占位。
///
/// 阴性对照见 LANE-FE.md：把 [buildLiveUrlFailurePlaceholder] 的返回值改回
/// `const SizedBox.shrink()`，第一条用例红；把控制器里的
/// `plPlayerController.lastPlayerError.value = message` 删掉，第三条用例红。
void main() {
  Future<void> pumpSurface(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(360 * 3, 640 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(width: 360, height: 640, child: child),
        ),
      ),
    );
  }

  group('直播取流失败面：占位 + 重试', () {
    testWidgets('isLoaded=false 且 lastPlayerError!=null → 出现文案与「重试」', (tester) async {
      var retries = 0;
      await pumpSurface(
        tester,
        buildLiveUrlFailurePlaceholder(
          isLoaded: false,
          lastPlayerError: '无法获取播放地址',
          onRetry: () => retries++,
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.text('无法获取播放地址'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);

      await tester.tap(find.text('重试'));
      expect(retries, 1, reason: '「重试」必须回到 queryLiveUrl');
    });

    testWidgets('已加载 / 无错误文本 → 不出占位（不遮挡播放器）', (tester) async {
      await pumpSurface(
        tester,
        buildLiveUrlFailurePlaceholder(
          isLoaded: true,
          lastPlayerError: '播放器加载失败',
          onRetry: () {},
        ),
      );
      expect(find.text('重试'), findsNothing);
      expect(find.text('播放器加载失败'), findsNothing);

      await pumpSurface(
        tester,
        buildLiveUrlFailurePlaceholder(
          isLoaded: false,
          lastPlayerError: null,
          onRetry: () {},
        ),
      );
      expect(find.text('重试'), findsNothing);
    });
  });

  group('直播控制器失败路径（源码契约）', () {
    final source = File(
      'lib/pages/live_room/controller.dart',
    ).readAsStringSync();

    String slice(String from, {required String to}) {
      final start = source.indexOf(from);
      expect(start, isNonNegative, reason: 'controller.dart 里找不到 `$from`');
      final end = source.indexOf(to, start + from.length);
      expect(end, greaterThan(start), reason: '`$from` 之后找不到 `$to`');
      return source.substring(start, end);
    }

    test('queryLiveUrl 的三条失败路径都写 lastPlayerError，对话框主按钮改为重试', () {
      final body = slice('Future<bool> queryLiveUrl({', to: 'late List<Stream> stream;');

      expect(
        body.contains('_failToLoadLiveUrl'),
        isTrue,
        reason: '失败必须经过统一的失败面入口（F1-04）',
      );
      expect(
        body.contains('lastPlayerError'),
        isTrue,
        reason: '失败写错误文本、成功清空，都要走 lastPlayerError',
      );
      expect(body.contains('_failToLoadLiveUrl(\'当前直播间未开播\')'), isTrue);
      expect(body.contains('_failToLoadLiveUrl(\'无法获取播放地址\')'), isTrue);
      expect(body.contains('_failToLoadLiveUrl(res.toString())'), isTrue);
      expect(
        body.contains('plPlayerController.lastPlayerError.value = null'),
        isTrue,
        reason: '重试成功后必须撤掉占位',
      );

      // 失败面：持久状态先写，再弹一次提示；对话框不再只有「关闭」。
      final failBody = slice(
        'void _failToLoadLiveUrl(',
        to: 'void _showDialog(String title)',
      );
      expect(
        failBody.indexOf('lastPlayerError.value = message'),
        lessThan(failBody.indexOf('_showDialog(message)')),
      );
      final dialog = slice('void _showDialog(String title)', to: 'onClose() {');
      expect(dialog.contains("'关闭'"), isFalse, reason: '「关闭」= 关掉后永久黑屏');
      expect(dialog.contains("'重试'"), isTrue);
      expect(dialog.contains('queryLiveUrl()'), isTrue);
    });

    test('失败写入不越过代际闸（已关页/新一轮取流后不再改共享单例）', () {
      final failBody = slice('void _failToLoadLiveUrl(', to: '  @override\n  void onClose()');
      expect(failBody.contains('isClosed'), isTrue);
      expect(
        failBody.contains('plPlayerController.lastPlayerError.value = message'),
        isTrue,
      );
    });
  });
}
