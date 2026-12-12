import 'dart:io';

import 'package:piliplusplus/pages/live_room/controller.dart';
import 'package:flutter_test/flutter_test.dart';

/// F1-03：`queryLiveUrl` 全链没有 `isClosed`/代际守卫。
///
/// 弱网时进直播间 A、请求未回就返回，再进直播间 B 或视频页：A 的响应回来
/// 仍会 `initLiveUrl` → `playerInit` → `setDataSource(isLive: true)` 写进
/// 全进程单例播放器（画面被换成 A 的流），还会用 `Get.context!` 在别人的
/// 页面上弹一个属于 A 的对话框。
///
/// 修法：`LiveUrlGeneration` 做代际闸（`next()` 开新一轮、`close()` 关页），
/// `queryLiveUrl` 的每个 `await` 之后都过一遍，迟到响应直接返回；`onClose`
/// 关闸。控制器需要真实路由才能构造（`roomId = Get.arguments`），
/// 所以「闸被接在哪些位置」用源码断言钉住（同 `live_source_flag_test.dart`）。
///
/// 阴性对照见 LANE-L.md：把 `isStale` 改成 `gen != _gen`（去掉 `_closed`）
/// 或让 `onClose` 不关闸，本文件必红。
void main() {
  final source = File(
    'lib/pages/live_room/controller.dart',
  ).readAsStringSync();

  String slice(String from, {String? to}) {
    final start = source.indexOf(from);
    expect(
      start,
      isNonNegative,
      reason: 'live_room/controller.dart 里找不到 `$from`',
    );
    if (to == null) return source.substring(start);
    final end = source.indexOf(to, start + from.length);
    expect(end, greaterThan(start), reason: '`$from` 之后找不到 `$to`');
    return source.substring(start, end);
  }

  group('LiveUrlGeneration：代际闸', () {
    test('关页（onClose）后在飞的响应全部作废', () {
      final guard = LiveUrlGeneration();
      final gen = guard.next();
      expect(guard.isStale(gen), isFalse);
      guard.close();
      expect(guard.isStale(gen), isTrue);
    });

    test('新一轮取流（换画质 / 错误重取）让上一轮作废', () {
      final guard = LiveUrlGeneration();
      final first = guard.next();
      final second = guard.next();
      expect(guard.isStale(first), isTrue);
      expect(guard.isStale(second), isFalse);
    });

    test('关页之后再发起取流也是作废的（关闸不可逆）', () {
      final guard = LiveUrlGeneration()..close();
      final gen = guard.next();
      expect(guard.isStale(gen), isTrue);
    });

    test('迟到响应不 setDataSource(isLive: true)、不弹窗', () async {
      final guard = LiveUrlGeneration();
      final gen = guard.next();
      var setDataSourceCalls = 0;
      var dialogs = 0;

      // 模拟 `queryLiveUrl`：await 之后过闸，闸已关就什么都不做。
      Future<void> lateQueryLiveUrl() async {
        await Future<void>.delayed(Duration.zero);
        if (guard.isStale(gen)) return;
        setDataSourceCalls += 1; // initLiveUrl → playerInit → setDataSource
        dialogs += 1; // _showDialog（未开播 / 取地址失败）
      }

      final pending = lateQueryLiveUrl();
      guard.close(); // onClose：用户先退回上一页
      await pending;

      expect(setDataSourceCalls, 0, reason: '单例播放器不能被旧响应劫持');
      expect(dialogs, 0, reason: '不能在别的页面上弹已离开直播间的对话框');
    });

    test('未关页的同一轮响应照常落地（闸不是恒真）', () async {
      final guard = LiveUrlGeneration();
      final gen = guard.next();
      var applied = 0;
      await Future<void>.delayed(Duration.zero);
      if (!guard.isStale(gen)) applied += 1;
      expect(applied, 1);
    });
  });

  group('直播间接线：闸接在每个 await 之后', () {
    test('queryLiveUrl 开闸 + 三处 await 后都过闸', () {
      final query = slice(
        'Future<bool> queryLiveUrl(',
        to: 'late List<Stream> stream;',
      );
      final open = query.indexOf('final gen = _liveUrlGen.next();');
      expect(open, isNonNegative, reason: '每次取流都要开新一轮代际');
      expect(
        open,
        lessThan(query.indexOf('await ConnectivityUtils.isWiFi')),
        reason: '开闸必须在本轮第一个 await 之前',
      );
      expect(
        RegExp(r'_liveUrlGen\.isStale\(gen\)').allMatches(query).length,
        3,
        reason: 'isWiFi / liveRoomInfo / initLiveUrl 三个 await 之后都要过闸',
      );
      // isLoaded 只能在闸内落：迟到响应不得把页面标成已加载。
      expect(
        query.indexOf('if (_liveUrlGen.isStale(gen)) return false;\n      isLoaded.value = true;'),
        isNonNegative,
      );
    });

    test('playerInit / initLiveUrl 关页后不再下发数据源', () {
      final playerInit = slice(
        'Future<void>? playerInit(',
        to: '/// 错误/看门狗恢复用的重取流回调',
      );
      expect(playerInit, contains('final source = _liveSource();'));
      expect(playerInit, contains('if (source == null)'));
      final buildSource = slice(
        'NetworkSource? _liveSource()',
        to: 'Future<void>? playerInit(',
      );
      expect(
        buildSource,
        contains('if (isClosed || url == null)'),
        reason: '迟到响应走到 playerInit 时必须被 isClosed 挡住',
      );

      final initLiveUrl = slice(
        'Future<void>? initLiveUrl(',
        to: 'Future<void> queryLiveInfoH5(',
      );
      expect(
        initLiveUrl.indexOf('if (isClosed) {\n      return null;\n    }'),
        isNonNegative,
      );
    });

    test('全文件只有 playerInit 一处 setDataSource 调用（迟到响应无第二落点）', () {
      expect(
        RegExp(r'plPlayerController\.setDataSource\(').allMatches(source).length,
        1,
      );
    });

    test('_showDialog 关页后直接返回（Get.context! 弹到别人页面上）', () {
      final dialog = slice('void _showDialog(', to: 'if (isClosed) {\n      return;\n    }');
      expect(dialog, isNotEmpty);
      expect(dialog, contains('void _showDialog(String title) {'));
    });

    test('onClose 先关闸，再复位单例语义与恢复回调', () {
      final close = slice('void onClose() {', to: 'super.onClose();');
      final shut = close.indexOf('_liveUrlGen.close();');
      expect(shut, isNonNegative, reason: 'onClose 必须使代际失效');
      expect(
        shut,
        lessThan(close.indexOf('stopService();')),
        reason: '先关闸再做其它收尾，避免收尾期间的响应落地',
      );
      expect(close, contains('plPlayerController.resetToVodSource();'));
    });
  });
}
