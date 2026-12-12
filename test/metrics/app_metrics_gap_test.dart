import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:piliplusplus/common/style/app_metrics.dart';
import 'package:piliplusplus/main.dart';
import 'package:piliplusplus/utils/compact_layout.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:piliplusplus/utils/storage_key.dart';

/// Batch13 L-ui5 —— `AppMetrics` 判据单一来源 + `gapForCenterDistance` token。
///
/// 两条口径：
/// 1. `AppMetrics.isCompactLayout` 只转发 `lib/utils/compact_layout.dart`，
///    本文件不再保留 `<320` 判据副本（Batch12 `REPORT-L-ui4.md` §5.4 残余）；
/// 2. 相邻可点中心距 ≥ [AppMetrics.minCenterDistance]（44）由一个派生 token
///    表达：`gapForCenterDistance = minCenterDistance - iconButton`
///    （常规 36+8 / 紧凑 32+12 都恰好 44），B10/B11 的行宽预算不再各写一份算式。
///
/// 阴性对照（nc/b13-ui5）：把 `gapForCenterDistance` 改成恒返 0 → 本文件
/// 「中心距 ≥ 44」与 `ui_compact_rows_test` 的 B10 7 入口全直出变红。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeBox<dynamic> settingBox;

  // Batch11 M2 后判据先读 `Pref.compactMode`，`Pref` 的静态箱在首次访问时
  // 从 `GStorage` 取，必须先注入假箱。
  setUpAll(() {
    settingBox = FakeBox<dynamic>('setting');
    GStorage.setting = settingBox;
  });
  setUp(() {
    settingBox.data.clear();
  });

  /// 在「硬件宽 × 界面缩放」档下读一组 token 读数。
  ///
  /// 方案 A 口径：`physicalSize = 硬件宽 × uiScale`、`dpr = uiScale` ⇒ 布局
  /// 约束 = 硬件宽；MediaQuery 走生产同一函数 [MyApp.contentMediaQuery]
  /// （不改 `size`）。所以 `hardwareWidth` 就是判据读到的宽度。
  Future<({double iconButton, double gap, bool compact, bool utilCompact})>
  readMetrics(
    WidgetTester tester, {
    required double hardwareWidth,
    required double uiScale,
  }) async {
    tester.view.physicalSize = Size(hardwareWidth * uiScale, 700 * uiScale);
    tester.view.devicePixelRatio = uiScale;
    addTearDown(tester.view.reset);
    late ({double iconButton, double gap, bool compact, bool utilCompact}) out;
    await tester.pumpWidget(
      MediaQuery(
        data: MyApp.contentMediaQuery(
          MediaQueryData(
            size: Size(hardwareWidth, 700),
            devicePixelRatio: uiScale,
          ),
        ),
        child: Builder(
          builder: (context) {
            out = (
              iconButton: AppMetrics.iconButton(context),
              gap: AppMetrics.gapForCenterDistance(context),
              compact: AppMetrics.isCompactLayout(context),
              utilCompact: isCompactLayout(context),
            );
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    return out;
  }

  testWidgets('常规档 (360,1.0)：iconButton 36 + gap 8 = 中心距 44', (tester) async {
    final m = await readMetrics(tester, hardwareWidth: 360, uiScale: 1.0);
    expect(m.compact, isFalse);
    expect(m.iconButton, 36.0);
    expect(m.gap, 8.0);
    expect(
      m.iconButton + m.gap,
      AppMetrics.minCenterDistance,
      reason: '占位宽 + 间隙必须恰好等于相邻中心距下限',
    );
  });

  testWidgets('紧凑档 (300,1.0)/(300,1.15)：iconButton 32 + gap 12 = 中心距 44', (
    tester,
  ) async {
    for (final (hardwareWidth, uiScale) in <(double, double)>[
      (300, 1.0),
      (300, 1.15),
    ]) {
      final m = await readMetrics(
        tester,
        hardwareWidth: hardwareWidth,
        uiScale: uiScale,
      );
      expect(m.compact, isTrue, reason: '($hardwareWidth,$uiScale) 应属紧凑档');
      expect(m.iconButton, 32.0, reason: '($hardwareWidth,$uiScale)');
      expect(m.gap, 12.0, reason: '($hardwareWidth,$uiScale)');
      expect(m.iconButton + m.gap, AppMetrics.minCenterDistance);
    }
  });

  testWidgets('回归矩阵 uiScale{1.0,1.15,1.5} × 硬件宽{300,360}：中心距恒 ≥44', (
    tester,
  ) async {
    for (final hardwareWidth in <double>[300, 360]) {
      for (final uiScale in <double>[1.0, 1.15, 1.5]) {
        final m = await readMetrics(
          tester,
          hardwareWidth: hardwareWidth,
          uiScale: uiScale,
        );
        final scene = '($hardwareWidth,$uiScale)';
        expect(
          m.gap,
          greaterThanOrEqualTo(0.0),
          reason: '$scene：占位宽不得吃掉中心距预算',
        );
        expect(
          m.iconButton + m.gap,
          greaterThanOrEqualTo(AppMetrics.minCenterDistance),
          reason: '$scene：相邻中心距 ${m.iconButton + m.gap} < 44',
        );
        expect(
          m.compact,
          m.utilCompact,
          reason: '$scene：AppMetrics 判据必须与 compact_layout 逐位一致',
        );
      }
    }
  });

  group('强制档（compactMode 三态 override）', () {
    testWidgets('true + 360 dp ⇒ 紧凑 gap 12（转发 compact_layout 的强制档）', (
      tester,
    ) async {
      settingBox.data[SettingBoxKey.compactMode] = true;
      final m = await readMetrics(tester, hardwareWidth: 360, uiScale: 1.0);
      expect(m.compact, isTrue);
      expect(m.utilCompact, isTrue, reason: '两者必须同源');
      expect(m.iconButton, 32.0);
      expect(m.gap, 12.0);
    });

    testWidgets('false + 300 dp ⇒ 常规 gap 8', (tester) async {
      settingBox.data[SettingBoxKey.compactMode] = false;
      final m = await readMetrics(tester, hardwareWidth: 300, uiScale: 1.15);
      expect(m.compact, isFalse);
      expect(m.utilCompact, isFalse);
      expect(m.iconButton, 36.0);
      expect(m.gap, 8.0);
    });
  });

  group('源码层断言', () {
    test('app_metrics.dart 不保留 <320 判据副本，改为转发 compact_layout', () {
      final src = File('lib/common/style/app_metrics.dart').readAsStringSync();
      expect(
        RegExp(r'\b320\b').hasMatch(src),
        isFalse,
        reason: '阈值只在 lib/utils/compact_layout.dart 里存在一份',
      );
      expect(
        RegExp(r'width\s*<').hasMatch(src),
        isFalse,
        reason: 'AppMetrics 自己不得再判有效宽',
      );
      expect(
        src.contains('compact_layout.isCompactLayout(context)'),
        isTrue,
        reason: '判据必须转发 compact_layout',
      );
    });

    test('B10/B11 行宽预算读 gapForCenterDistance，不再各写一份算式', () {
      for (final path in [
        'lib/pages/mine/view.dart',
        'lib/pages/episode_panel/view.dart',
      ]) {
        final src = File(path).readAsStringSync();
        expect(
          RegExp(r'minCenterDistance\s*-\s*buttonWidth').hasMatch(src),
          isFalse,
          reason: '$path 应读 AppMetrics.gapForCenterDistance，不写字面算式',
        );
        expect(
          src.contains('AppMetrics.gapForCenterDistance(context)'),
          isTrue,
          reason: '$path 应读 AppMetrics.gapForCenterDistance',
        );
      }
    });
  });
}

/// 只实现紧凑模式路径用到的 `Box` API；其余成员直接炸。
class FakeBox<T> implements Box<T> {
  FakeBox(this.name);

  @override
  final String name;

  final Map<dynamic, T> data = {};

  @override
  bool containsKey(dynamic key) => data.containsKey(key);

  @override
  T? get(dynamic key, {T? defaultValue}) =>
      data.containsKey(key) ? data[key] : defaultValue;

  @override
  Future<void> put(dynamic key, T value) async {
    data[key] = value;
  }

  @override
  Future<void> delete(dynamic key) async {
    data.remove(key);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('FakeBox.${invocation.memberName} 未实现');
}
