import 'package:PiliPlus/pages/rcmd/controller.dart';
import 'package:flutter_test/flutter_test.dart';

/// P2-6 回归：首页推荐刷新失败不得“假成功”。
///
/// 只有“开启保留上次推荐 + 确实有旧列表”才保留旧数据（基类会提示一次）；
/// 其余情况交回基类置 Error，页面才能显示错误页/重试。
///
/// 阴性对照：把 `shouldKeepLastData` 改回 `=> enableSaveLastData`（旧行为），
/// “首刷失败/无旧数据”两条断言变红。
void main() {
  group('rcmd 刷新失败决策', () {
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

    test('关闭“保留上次推荐”→ 失败一律置 Error', () {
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
}
