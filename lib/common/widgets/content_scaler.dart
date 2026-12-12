import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// 界面缩放（`uiScale`）的运行时唯一来源（方案 A）。
///
/// 方案 A 之前 `uiScale` 是 binding 层全局 dpr 变换（整棵树坐标系除以 s，
/// 交互控件与网格瓦片一起被缩）。退出 binding 之后缩放只剩内容层：
/// - 启动时由 `main()` 从 `Pref.uiScale` 填一次；
/// - 设置页保存/重置时写一次（`style_settings.dart`）；
/// - `MyApp.buildContent` 用 [ValueListenableBuilder] 监听它 —— 设置页改完
///   走的是 `Get.appUpdate()`，那不会重建 `runApp(const MyApp())`，缩放值的
///   传播必须自带重建入口。
final ValueNotifier<double> contentScale = ValueNotifier<double>(1.0);

/// 把 [contentScale] 下发给内容层。
///
/// 消费方是 [ScaledContent] / [ContentScaler]（或直接读 [ContentScaleScope.of]
/// 做非绘制类换算）。网格瓦片**不得**读取它（DESIGN-A-IMPL §3）。
class ContentScaleScope extends InheritedWidget {
  const ContentScaleScope({
    super.key,
    required this.scale,
    required super.child,
  });

  final double scale;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ContentScaleScope>()?.scale ??
      1.0;

  @override
  bool updateShouldNotify(ContentScaleScope oldWidget) =>
      scale != oldWidget.scale;
}

/// 内容面包装：读取 [ContentScaleScope] 的当前缩放，交给 [ContentScaler]。
///
/// 这是 `lib/` 里**唯一**把界面缩放落到具体内容面的入口，接线点必须满足：
/// - 内容是「自然尺寸」的（图片等），没有网格/瀑布流算出的 `mainAxisExtent`；
/// - 不在网格瓦片里（DESIGN-A-IMPL §3：瓦片内容尺寸由列宽单独控制）。
///
/// 布局语义：子级可用空间 = 父级约束 / scale，占位 = 子级尺寸 × scale ⇒
/// 横向不可能比父级给的宽度更宽（`RenderContentScaler.performLayout` 的除法保证）。
/// 在**紧宽**约束下（如 `SliverToBoxAdapter` 直接包）宽度会被父级夹回，
/// 此时的放大体现在绘制尺寸与高度上（`RenderBox.localToGlobal` 会算进缩放）。
class ScaledContent extends StatelessWidget {
  const ScaledContent({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ContentScaler(
    scale: ContentScaleScope.of(context),
    child: child,
  );
}

/// 内容缩放容器：子级按 [scale] 放大，且**父级看到放大后的尺寸**。
///
/// 与 `Transform.scale` 的根本差别在布局阶段：
/// - `Transform.scale` 只改绘制矩阵，父容器仍按未缩放尺寸分配 ⇒ 视觉裁切/
///   留白，`getSize` 也不变，只能用于「盒子已经够大」的面（播放器画面）；
/// - 本类在 `performLayout` 里按 `child.size * scale` 占位，所以父级
///   （Column/ListView/正文区）会重排，点击命中经 `hitTestChildren` +
///   `applyPaintTransform` 换算回子级坐标（InkWell 不会漂移）。
///
/// 不要放进网格/瀑布流瓦片：瓦片的内容尺寸由列宽单独控制，再乘缩放会横向
/// 溢出（`Grid.videoCardHMinWidth` 的 374 dp 下限在 300 dp 屏上已不够，
/// `s_cap(300,110) ≈ 0.54 < 1`）。
class ContentScaler extends SingleChildRenderObjectWidget {
  const ContentScaler({
    super.key,
    this.scale = 1.0,
    this.alignment = Alignment.topLeft,
    super.child,
  });

  final double scale;
  final Alignment alignment;

  @override
  RenderContentScaler createRenderObject(BuildContext context) =>
      RenderContentScaler(scale: scale, alignment: alignment);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderContentScaler renderObject,
  ) {
    renderObject
      ..scale = scale
      ..alignment = alignment;
  }
}

class RenderContentScaler extends RenderProxyBox {
  RenderContentScaler({
    double scale = 1.0,
    Alignment alignment = Alignment.topLeft,
  }) : this._(scale, alignment);

  RenderContentScaler._(this._scale, this._alignment);

  double get scale => _scale;
  double _scale;
  set scale(double value) {
    if (value == _scale) return;
    _scale = value;
    markNeedsLayout();
  }

  Alignment get alignment => _alignment;
  Alignment _alignment;
  set alignment(Alignment value) {
    if (value == _alignment) return;
    _alignment = value;
    markNeedsLayout();
  }

  /// 子级（未缩放）占位在自身盒内的左上角偏移。
  Offset _childOffset(Size childSize) => _alignment.alongOffset(
    Offset(
      size.width - childSize.width * _scale,
      size.height - childSize.height * _scale,
    ),
  );

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    // 放大后的占地要装进父级给的约束 ⇒ 子级可用空间按缩放折算。
    child.layout(constraints.loosen() / _scale, parentUsesSize: true);
    size = constraints.constrain(
      Size(child.size.width * _scale, child.size.height * _scale),
    );
  }

  /// 与 [performLayout] 同一条算式，供只查 dry layout 的父级（如
  /// `IntrinsicWidth`/`Wrap`）使用。
  ///
  /// `RenderProxyBoxMixin` 默认把 `getDryLayout` 原样透传给 child，会漏掉
  /// 缩放：scale 1.5 时父级拿到未折算的子级尺寸。
  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final child = this.child;
    if (child == null) return constraints.smallest;
    final childSize = child.getDryLayout(constraints.loosen() / _scale);
    return constraints.constrain(
      Size(childSize.width * _scale, childSize.height * _scale),
    );
  }

  // 四个 intrinsic 与 performLayout 同口径：把查询尺寸折算回子级坐标系，
  // 再把子级返回值放大。不覆写时 `RenderProxyBoxMixin` 会透传未缩放值。
  @override
  double computeMinIntrinsicWidth(double height) {
    final child = this.child;
    if (child == null) return 0.0;
    return child.getMinIntrinsicWidth(height / _scale) * _scale;
  }

  @override
  double computeMaxIntrinsicWidth(double height) {
    final child = this.child;
    if (child == null) return 0.0;
    return child.getMaxIntrinsicWidth(height / _scale) * _scale;
  }

  @override
  double computeMinIntrinsicHeight(double width) {
    final child = this.child;
    if (child == null) return 0.0;
    return child.getMinIntrinsicHeight(width / _scale) * _scale;
  }

  @override
  double computeMaxIntrinsicHeight(double width) {
    final child = this.child;
    if (child == null) return 0.0;
    return child.getMaxIntrinsicHeight(width / _scale) * _scale;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) return;
    final childOffset = offset + _childOffset(child.size);
    context.canvas.save();
    context.canvas.translate(childOffset.dx, childOffset.dy);
    context.canvas.scale(_scale, _scale);
    context.paintChild(child, Offset.zero);
    context.canvas.restore();
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final child = this.child;
    if (child == null) return false;
    final transform = _paintTransform(child.size);
    return result.addWithPaintTransform(
      transform: transform,
      position: position,
      hitTest: (result, transformed) =>
          child.hitTest(result, position: transformed),
    );
  }

  @override
  void applyPaintTransform(RenderObject child, Matrix4 transform) {
    transform.multiply(_paintTransform((child as RenderBox).size));
  }

  /// 子级（未缩放）坐标系 ← 自身坐标系的仿射变换：先平移对齐，再缩放。
  Matrix4 _paintTransform(Size childSize) {
    final offset = _childOffset(childSize);
    return Matrix4.identity()
      ..translateByDouble(offset.dx, offset.dy, 0, 1)
      ..scaleByDouble(_scale, _scale, 1, 1);
  }
}
