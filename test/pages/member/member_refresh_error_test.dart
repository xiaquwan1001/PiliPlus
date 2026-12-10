import 'package:PiliPlus/models_new/space/space/data.dart';
import 'package:PiliPlus/pages/member/controller.dart';
import 'package:flutter_test/flutter_test.dart';

/// P2-7 回归：空间页刷新失败不得降级成“空空间”。
/// 有上次数据 → 保留；首次加载失败 → 交回基类置 Error（真正的错误页 + 重试）。
///
/// 阴性对照：把 `shouldKeepMemberData` 改成恒为 true（旧行为：Success(null)），
/// “无数据 → false”断言变红。
void main() {
  group('member 刷新失败决策', () {
    test('已有空间数据 → 保留，不重建 TabController/不覆盖用户名', () {
      expect(shouldKeepMemberData(SpaceData()), isTrue);
    });

    test('无空间数据（首次加载失败）→ 不得伪造成空空间', () {
      expect(shouldKeepMemberData(null), isFalse);
    });
  });
}
