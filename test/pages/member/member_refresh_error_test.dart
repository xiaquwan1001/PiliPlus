import 'dart:async';

import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/models_new/space/space/data.dart';
import 'package:piliplusplus/pages/member/controller.dart';
import 'package:flutter_test/flutter_test.dart';

/// 探针控制器：请求由 Completer 控制，全程无网络、无 UI。
class _ProbeMemberController extends MemberController {
  _ProbeMemberController() : super(mid: 1);

  final requests = <Completer<LoadingState<SpaceData>>>[];
  final toasts = <String?>[];

  @override
  Future<LoadingState<SpaceData>> customGetData() {
    final completer = Completer<LoadingState<SpaceData>>();
    requests.add(completer);
    return completer.future;
  }

  @override
  void onRefreshErrorToast(String? errMsg, {bool keptData = true}) =>
      toasts.add(errMsg);
}

/// P2-7 回归：空间页刷新失败不得降级成“空空间”。
/// 有上次数据 → 保留（基类提示一次）；首次加载失败 → 交回基类置 Error
/// （真正的错误页 + 重试），不再伪造 `Success(null)`、不覆盖用户名。
///
/// 阴性对照（改回旧实现 → 本文件变红）：
/// - `handleError => true`（旧 bug，伪造空空间）：第二例停在 Loading/Success，变红；
/// - `handleError => false`：第二例基类不保留、有数据的用例变红。
void main() {
  group('member 刷新失败决策（纯函数）', () {
    test('已有空间数据 → 保留，不重建 TabController/不覆盖用户名', () {
      expect(shouldKeepMemberData(SpaceData()), isTrue);
    });

    test('无空间数据（首次加载失败）→ 不得伪造成空空间', () {
      expect(shouldKeepMemberData(null), isFalse);
    });
  });

  group('MemberController 接线（handleError → loadingState）', () {
    test('已有空间数据 → handleError 返回 true，刷新失败保留旧数据并提示一次', () async {
      final controller = _ProbeMemberController();
      final data = SpaceData();
      controller.loadingState.value = Success(data);
      expect(controller.handleError('网络错误'), isTrue);

      final refresh = controller.queryData();
      controller.requests.single.complete(const Error('网络错误'));
      await refresh;

      expect(controller.loadingState.value.dataOrNull, same(data));
      expect(controller.toasts, ['网络错误']);
    });

    test('首次加载失败 → handleError 返回 false，基类真的置 Error', () async {
      final controller = _ProbeMemberController();
      expect(controller.handleError('网络错误'), isFalse);

      final first = controller.queryData();
      controller.requests.single.complete(const Error('网络错误'));
      await first;

      expect(controller.loadingState.value, isA<Error>());
      expect(controller.toasts, isEmpty);
    });
  });
}
