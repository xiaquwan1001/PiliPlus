import 'package:piliplusplus/main.dart' show MyApp;
import 'package:piliplusplus/utils/compact_layout.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:piliplusplus/utils/storage_key.dart';
import 'package:piliplusplus/utils/storage_pref.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fake_box.dart';

/// Batch11 M2 —— 「紧凑模式」三态开关（`Pref.compactMode`，`bool?`）。
///
/// null=自动（按布局宽 <320dp 判定，阈值不变）/ true=强制紧凑 /
/// false=强制常规。`isCompactLayout` 必须先读强制档，再走自动档。
///
/// 阴性对照（本 lane 另跑）：
/// - nc/b11-m2-2：`isCompactLayout` 忽略强制档（删掉 `forced != null` 分支）
///   → 「true + 360 ⇒ true」「false + 300 ⇒ false」两条变红。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeBox<dynamic> setting;

  setUpAll(() {
    setting = FakeBox<dynamic>('setting');
    // Pref 的静态箱在首次访问时从 GStorage 取值，必须先注入。
    GStorage.setting = setting;
  });

  setUp(() {
    setting.data.clear();
  });

  Future<bool> readIsCompact(WidgetTester tester, MediaQueryData scaled) async {
    late bool result;
    await tester.pumpWidget(
      MediaQuery(
        data: scaled,
        child: Builder(
          builder: (context) {
            result = isCompactLayout(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    return result;
  }

  /// 生产坐标系（方案 A）：布局宽 = 硬件逻辑宽，`uiScale` 不再进约束。
  MediaQueryData layoutAt(double hardwareWidth) => MyApp.contentMediaQuery(
    MediaQueryData(size: Size(hardwareWidth, 700), devicePixelRatio: 1.0),
  );

  group('自动档（compactMode 无值 = null）', () {
    testWidgets('null + 300 dp ⇒ 紧凑（自动档现状不变）', (tester) async {
      expect(Pref.compactMode, isNull);
      expect(await readIsCompact(tester, layoutAt(300)), isTrue);
    });

    testWidgets('null + 360 dp ⇒ 正常（自动档现状不变）', (tester) async {
      expect(Pref.compactMode, isNull);
      expect(await readIsCompact(tester, layoutAt(360)), isFalse);
    });
  });

  group('强制档', () {
    testWidgets('true + 360 dp ⇒ 紧凑（强制紧凑压过自动判定）', (tester) async {
      setting.data[SettingBoxKey.compactMode] = true;
      expect(Pref.compactMode, isTrue);
      expect(await readIsCompact(tester, layoutAt(360)), isTrue);
    });

    testWidgets('false + 300 dp ⇒ 正常（强制常规，用户自担溢出风险）', (tester) async {
      setting.data[SettingBoxKey.compactMode] = false;
      expect(Pref.compactMode, isFalse);
      expect(await readIsCompact(tester, layoutAt(300)), isFalse);
    });
  });

  group('三态存储 round-trip（bool?）', () {
    test('true/false/null 逐一遍历，null 不被写成 false', () async {
      await GStorage.setting.put(SettingBoxKey.compactMode, true);
      expect(Pref.compactMode, isTrue);

      await GStorage.setting.put(SettingBoxKey.compactMode, false);
      expect(Pref.compactMode, isFalse);

      // 「自动」= 删 key（箱内无值 = null），不是 put false。
      await GStorage.setting.delete(SettingBoxKey.compactMode);
      expect(
        setting.data.containsKey(SettingBoxKey.compactMode),
        isFalse,
        reason: '选「自动」必须删 key，null 不得落箱成 false',
      );
      expect(Pref.compactMode, isNull);
    });
  });
}
