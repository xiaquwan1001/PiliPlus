import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:piliplusplus/common/skeleton/video_card_h.dart';
import 'package:piliplusplus/common/widgets/content_scaler.dart';
import 'package:piliplusplus/main.dart';
import 'package:piliplusplus/utils/compact_layout.dart';
import 'package:piliplusplus/utils/grid.dart';
import 'package:piliplusplus/utils/storage.dart';

/// 方案 A「缩放退出 binding」的门禁。
///
/// 不变量：`uiScale` **不再进入任何布局约束**。
/// - `MediaQuery.size` = 硬件逻辑宽（不由 uiScale 除）；
/// - 紧凑判据、网格瓦片宽、交互控件尺寸只由硬件宽决定；
/// - 界面缩放只剩内容层（`ContentScaler` / `ContentScaleScope`）。
///
/// 夹具口径：[pumpAtHardware] 把 `uiScale` 折进 `devicePixelRatio`（物理表面 =
/// 硬件宽 × uiScale，dpr = uiScale）⇒ 逻辑约束 = 硬件宽，与方案 A 之后
/// `WidgetsFlutterBinding` 的 `physicalConstraints / devicePixelRatio` 同一条
/// 算式。这样三档 uiScale 是**真实变量**，而不是把被测逻辑写进夹具。
///
/// 阴性对照（nc/b13-scaleA）：让 `MyApp.contentMediaQuery` 仍除 `size`
/// （= 方案 A 之前 `scaledMediaQuery` 的行为）⇒「同一硬件宽三档布局宽一致」
/// 与「网格瓦片宽逐位相等」变红。
void main() {
  setUpAll(() {
    // Pref 静态箱首次访问时从 GStorage 取值（Grid.smallCardWidth 读 Pref）。
    GStorage.setting = _FakeBox<dynamic>('setting');
    GStorage.video = _FakeBox<dynamic>('video');
    GStorage.localCache = _FakeBox<dynamic>('localCache');
  });

  test('contentMediaQuery 只改 textScaler/padding，不动 size/viewInsets/dpr', () {
    const base = MediaQueryData(
      size: Size(300, 700),
      devicePixelRatio: 1.15,
      viewInsets: EdgeInsets.only(bottom: 120),
      padding: EdgeInsets.only(top: 24),
      viewPadding: EdgeInsets.only(top: 24),
    );
    final out = MyApp.contentMediaQuery(
      base,
      barPadding: const EdgeInsets.only(top: 30),
      textScaler: const TextScaler.linear(1.1),
    );
    expect(out.size, base.size, reason: '硬件逻辑尺寸不得被缩放除');
    expect(out.viewInsets, base.viewInsets, reason: '键盘 inset 必须保持真实 dp');
    expect(out.devicePixelRatio, base.devicePixelRatio);
    expect(
      out.padding,
      const EdgeInsets.only(top: 30),
      reason: '系统栏 padding 取注入值',
    );
    expect(out.viewPadding, const EdgeInsets.only(top: 30));
    expect(out.textScaler, const TextScaler.linear(1.1));
  });

  testWidgets('同一硬件宽 300：uiScale 1.0/1.15/1.5 的布局宽与紧凑判据一致', (tester) async {
    final layouts = <(double, double, bool)>[];
    for (final uiScale in <double>[1.0, 1.15, 1.5]) {
      final read = <double>[];
      bool? compact;
      await tester.pumpAtHardware(
        hardwareWidth: 300,
        uiScale: uiScale,
        child: Builder(
          builder: (context) {
            read.add(MediaQuery.sizeOf(context).width);
            compact = isCompactLayout(context);
            return const SizedBox.shrink();
          },
        ),
      );
      layouts.add((
        tester.getSize(find.byType(Scaffold)).width,
        read.single,
        compact!,
      ));
    }
    expect(
      layouts.map((e) => e.$1).toList(),
      <double>[300, 300, 300],
      reason: '布局宽只由硬件宽决定（不除 uiScale），实测 $layouts',
    );
    expect(
      layouts.map((e) => e.$2).toList(),
      <double>[300, 300, 300],
      reason: 'MediaQuery.size 必须是硬件逻辑宽，实测 $layouts',
    );
    expect(
      layouts.map((e) => e.$3).toList(),
      <bool>[true, true, true],
      reason: '紧凑判据只看硬件宽 300 < $compactWidthThreshold，实测 $layouts',
    );
  });

  testWidgets('网格瓦片宽（videoCardHDelegate）在 uiScale 1.0/1.15 下逐位相等', (
    tester,
  ) async {
    Future<double> firstTileWidth(double uiScale) async {
      await tester.pumpAtHardware(
        hardwareWidth: 300,
        uiScale: uiScale,
        child: CustomScrollView(
          slivers: [
            SliverGrid(
              gridDelegate: Grid.videoCardHDelegate(),
              delegate: SliverChildBuilderDelegate(
                (context, index) => const VideoCardHSkeleton(),
                childCount: 4,
              ),
            ),
          ],
        ),
      );
      return tester.getSize(find.byType(VideoCardHSkeleton).first).width;
    }

    final w10 = await firstTileWidth(1.0);
    final w115 = await firstTileWidth(1.15);
    expect(w115, w10, reason: '瓦片宽随 uiScale 变了：$w10 vs $w115');
    expect(
      w10,
      300.0,
      reason: '300 dp 单列瓦片应无条件铺满硬件宽（不与 uiScale 相关）',
    );
  });

  testWidgets('ContentScaler 让父级看到放大后的尺寸（布局层缩放）', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: ContentScaler(
            scale: 1.5,
            child: SizedBox(key: Key('inner'), width: 100, height: 50),
          ),
        ),
      ),
    );
    expect(
      tester.getSize(find.byType(ContentScaler)),
      const Size(150, 75),
      reason: 'Transform.scale 只改绘制矩阵，父级仍按 100×50 分配；本类必须占 150×75',
    );
    expect(tester.getSize(find.byKey(const Key('inner'))), const Size(100, 50));
  });

  testWidgets('ContentScaler 的子级约束按缩放折算（不会装不进父级）', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: SizedBox(
            width: 300,
            height: 200,
            child: ContentScaler(
              scale: 1.5,
              child: SizedBox(key: Key('inner'), width: 1000, height: 1000),
            ),
          ),
        ),
      ),
    );
    expect(tester.getSize(find.byType(ContentScaler)), const Size(300, 200));
    expect(
      tester.getSize(find.byKey(const Key('inner'))),
      const Size(200, 133.33333333333334),
      reason: '子级可用空间 = 父级约束 / scale（300/1.5 × 200/1.5）',
    );
  });

  testWidgets('ContentScaler 点击命中换算回子级坐标（InkWell 不漂移）', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: ContentScaler(
            scale: 2.0,
            child: SizedBox(
              width: 100,
              height: 50,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => taps++,
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      ),
    );
    // 放大后子级占 0..200 × 0..100；点 (150,75) 应落在子级 (75,37.5) 内。
    await tester.tapAt(const Offset(150, 75));
    expect(taps, 1, reason: '命中未换算回子级坐标 ⇒ 点击漂移');
    await tester.tapAt(const Offset(250, 75));
    expect(taps, 1, reason: '超出放大后盒子的点击不应命中');
  });

  testWidgets('改 contentScale 后 ContentScaleScope 更新且 MediaQuery.size 不变', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(300, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    addTearDown(() => contentScale.value = 1.0);
    contentScale.value = 1.0;

    final seen = <(double, double)>[];
    await tester.pumpWidget(
      MaterialApp(
        builder: MyApp.buildContent,
        home: Builder(
          builder: (context) {
            seen.add((
              ContentScaleScope.of(context),
              MediaQuery.sizeOf(context).width,
            ));
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(seen.last, (1.0, 300.0));

    contentScale.value = 1.15;
    await tester.pump();
    expect(
      seen.last,
      (1.15, 300.0),
      reason: '改 uiScale 必须重建内容层，且不改变 MediaQuery.size',
    );
  });
}

/// 只实现读路径用到的 `Box` API；其余成员直接炸。
class _FakeBox<T> implements Box<T> {
  _FakeBox(this.name);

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
      throw UnimplementedError('_FakeBox.${invocation.memberName} 未实现');
}

extension _PumpAtHardware on WidgetTester {
  /// 模拟「硬件逻辑宽 × 界面缩放」：物理表面 = 硬件宽 × uiScale、
  /// `devicePixelRatio = uiScale` ⇒ 逻辑约束 = 硬件宽（方案 A 口径）。
  /// MediaQuery 走生产同一函数 [MyApp.contentMediaQuery]。
  Future<void> pumpAtHardware({
    required double hardwareWidth,
    required double uiScale,
    required Widget child,
  }) async {
    view.physicalSize = Size(hardwareWidth * uiScale, 600 * uiScale);
    view.devicePixelRatio = uiScale;
    addTearDown(view.reset);
    // 缩放值本身也置成该档：这样「contentMediaQuery 误把 size 除掉缩放」
    // 这类回归能被下面的断言抓住（否则档位只是摆设）。
    contentScale.value = uiScale;
    addTearDown(() => contentScale.value = 1.0);
    final content = MyApp.contentMediaQuery(
      MediaQueryData(
        size: Size(hardwareWidth, 600),
        devicePixelRatio: uiScale,
      ),
    );
    await pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: content,
          child: Scaffold(body: child),
        ),
      ),
    );
    await pump();
  }
}
