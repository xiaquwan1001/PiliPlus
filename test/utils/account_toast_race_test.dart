// 启动早期 toast 竞态（B13 / L-toastfix）。
//
// 现场：elden 平板冒烟 `../2026-12-12-batch12/evidence-elden/pp5923.log` ——
// `AccountManager.toast` 在 `SmartDialog` 的 `contextToast`（late 字段）赋值前
// 调用 `showToast`，抛未捕获 `LateInitializationError` 且提示丢失。
// 这里从三个角度钉住修复：真机同款的真实 `SmartDialog`、可注入 fake 的投递计数、
// 以及「守卫只吞未就绪，别的错误照旧上抛」。

import 'package:dio/dio.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:piliplusplus/common/widgets/app_toast.dart';
import 'package:piliplusplus/utils/accounts/account_manager/account_mgr.dart';

const _testUrl = 'https://api.bilibili.com/x/test';

DioException _connectionError() => DioException.connectionError(
  requestOptions: RequestOptions(path: _testUrl),
  reason: 'test-offline',
);

/// 未就绪时 `SmartDialog` 抛的正是这个字符串（`LateError.toString()`），
/// 守卫按前缀识别；fake 用它模拟同类错误。
class _ToastNotReadyError extends Error {
  @override
  String toString() =>
      "LateInitializationError: Field 'contextToast' has not been initialized.";
}

void main() {
  late Future<void> Function(String message) originalShowToast;
  late List<String> delivered;

  setUp(() {
    originalShowToast = AppToast.showToast;
    delivered = <String>[];
  });

  tearDown(() => AppToast.showToast = originalShowToast);

  testWidgets('启动早期未就绪：不抛未捕获异常，等 Overlay 建好后只投递一次', (tester) async {
    // 不注入 fake：走真实的 SmartDialog.showToast，复现真机时序。
    AccountManager.toast(_connectionError());
    await tester.pump();

    expect(
      tester.takeException(),
      isNull,
      reason: '未就绪不该抛未捕获 LateInitializationError',
    );
    expect(
      find.textContaining('连接错误'),
      findsNothing,
      reason: '没建 Overlay 时投不出去，只能等',
    );

    // 首帧建起 FlutterSmartDialog（真机上这一步在启动早期完成）后，守卫重试投递。
    await tester.pumpWidget(
      MaterialApp(
        builder: FlutterSmartDialog.init(
          builder: (_, child) => child ?? const SizedBox.shrink(),
        ),
        home: const Scaffold(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 40));
    await tester.pump();

    expect(find.textContaining('连接错误'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 不会因为重试而重复投递。
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('连接错误'), findsOneWidget);

    SmartDialog.dismiss(status: SmartStatus.allToast);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('正常就绪：立即投递一次，不重复', (tester) async {
    AppToast.showToast = (message) async => delivered.add(message);

    AccountManager.toast(_connectionError());
    await tester.pump();

    expect(delivered, hasLength(1));
    expect(delivered.single, contains('连接错误，请检查网络设置'));
    expect(delivered.single, contains(_testUrl));
    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(milliseconds: 200));
    expect(delivered, hasLength(1), reason: '就绪后不该再重试出第二条');
  });

  testWidgets('dioError 完成早于就绪：先挂起，就绪后补投一次', (tester) async {
    var ready = false;
    var attempts = 0;
    AppToast.showToast = (message) async {
      attempts++;
      if (!ready) throw _ToastNotReadyError();
      delivered.add(message);
    };

    AccountManager.toast(_connectionError());
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(delivered, isEmpty);
    expect(attempts, greaterThan(0), reason: '未就绪时应该发起过投递尝试');

    ready = true;
    await tester.pump(const Duration(milliseconds: 100));
    expect(delivered, hasLength(1));
    expect(delivered.single, contains('连接错误，请检查网络设置'));

    await tester.pump(const Duration(milliseconds: 200));
    expect(delivered, hasLength(1), reason: '就绪后只补投一次');
  });

  testWidgets('dioError 完成晚于就绪：就绪态下直接投递一次', (tester) async {
    AppToast.showToast = (message) async => delivered.add(message);

    AccountManager.toast(_connectionError());
    // `dioError` 的 then 回调还在微任务队列里，此刻 Overlay 已经建好。
    await tester.pump();

    expect(delivered, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('守卫只拦未就绪，其它错误照旧上抛（不是裸 catch）', (tester) async {
    AppToast.showToast = (message) async => throw StateError('boom');

    await expectLater(AppToast.showWhenReady('x'), throwsA(isA<StateError>()));
    expect(tester.takeException(), isNull, reason: '测试里自己接了，不该再进 zone');
  });
}
