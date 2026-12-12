import 'dart:async';
import 'dart:io';

import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/pages/rcmd/controller.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// 探针控制器：请求由 Completer 控制，全程无网络、无 UI。
class _ProbeRcmdController extends RcmdController {
  final requests = <Completer<LoadingState>>[];
  final toasts = <String>[];

  @override
  Future<LoadingState> customGetData() {
    final completer = Completer<LoadingState>();
    requests.add(completer);
    return completer.future;
  }

  @override
  void onRefreshErrorToast(String? errMsg, {bool keptData = true}) =>
      toasts.add('${keptData ? '保留旧数据' : '子类已处理'}:$errMsg');
}

/// P2-6 回归：首页推荐刷新失败不得“假成功”。
///
/// 只有“开启保留上次推荐 + 确实有旧列表”才保留旧数据（基类会提示一次）；
/// 其余情况交回基类置 Error，页面才能显示错误页/重试。
///
/// P2-5：`RcmdController.keepDataOnRefreshError` 跟随 `enableSaveLastData`，
/// 因此关掉保留开关后“有旧列表时刷新失败”也真的走 Error，而不是被基类的
/// “刷新失败保留上次内容”分支兜住。
///
/// 阴性对照（改回旧实现 → 本文件变红）：
/// - `RcmdController.handleError => enableSaveLastData`（旧 bug）：首刷失败停在
///   Loading，第一例断言变红；
/// - 去掉 `keepDataOnRefreshError` 覆盖：第二例保留旧列表，断言变红。
void main() {
  late Directory tempDir;

  setUpAll(() async {
    // `RcmdController` 的 `rcmdSource` / `enableSaveLastData` 默认值来自设置盒。
    tempDir = await Directory.systemTemp.createTemp('piliplus-lane-r-rcmd-');
    Hive.init(tempDir.path);
    GStorage.regAdapter();
    GStorage.setting = await Hive.openBox('setting');
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  group('rcmd 刷新失败决策（纯函数）', () {
    test('有旧列表且开启保留 → 保留（不置 Error）', () {
      expect(
        shouldKeepLastData(enableSaveLastData: true, hasData: true),
        isTrue,
      );
    });

    test('首次加载失败（无旧数据）→ 不得吞成成功，交回基类置 Error', () {
      expect(
        shouldKeepLastData(enableSaveLastData: true, hasData: false),
        isFalse,
      );
    });

    test('关闭“保留上次推荐”→ 不保留旧数据', () {
      expect(
        shouldKeepLastData(enableSaveLastData: false, hasData: true),
        isFalse,
      );
      expect(
        shouldKeepLastData(enableSaveLastData: false, hasData: false),
        isFalse,
      );
    });
  });

  group('RcmdController 接线（handleError → loadingState）', () {
    test('首刷失败（无旧数据）→ 真的置 Error，不再停在 Loading', () async {
      final controller = _ProbeRcmdController();

      final first = controller.queryData();
      controller.requests.single.complete(const Error('网络错误'));
      await first;

      expect(controller.loadingState.value, isA<Error>());
      expect(controller.toasts, isEmpty);
    });

    test('关闭“保留上次推荐”+ 有旧列表 → 刷新失败真的置 Error', () async {
      final controller = _ProbeRcmdController()..enableSaveLastData = false;

      final first = controller.queryData();
      controller.requests[0].complete(Success(<String>['old']));
      await first;
      expect(controller.loadingState.value.data, ['old']);

      final refresh = controller.onRefresh();
      controller.requests[1].complete(const Error('网络错误'));
      await refresh;

      expect(controller.loadingState.value, isA<Error>());
    });

    test('开启保留 + 有旧列表 → 保留旧数据并提示一次，不置 Error', () async {
      final controller = _ProbeRcmdController();

      final first = controller.queryData();
      controller.requests[0].complete(Success(<String>['old']));
      await first;

      final refresh = controller.onRefresh();
      controller.requests[1].complete(const Error('网络错误'));
      await refresh;

      expect(controller.loadingState.value.data, ['old']);
      expect(controller.toasts, ['子类已处理:网络错误']);
    });
  });
}
