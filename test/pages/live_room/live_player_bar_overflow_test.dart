import 'package:piliplusplus/models/common/video/base_quality.dart';
import 'package:piliplusplus/pages/live_room/widgets/bottom_control.dart';
import 'package:piliplusplus/pages/live_room/widgets/room_title.dart';
import 'package:piliplusplus/plugin/pl_player/models/video_fit_type.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 真机（vivo V2454A / Android 15，面板 1440x3168，系统「显示大小」调到最大
/// ⇒ dpr≈4.8、逻辑宽约 300dp）竖屏播放直播的两处 IT 缺陷：
///
/// - 播放器底部控制条：`RIGHT OVERFLOWED BY 36 PIXELS`，全屏按钮被挤出屏幕。
///   宽度账（修复前）：播放 42 + 刷新/屏蔽/弹幕/弹幕设置/全屏 34*5 + 间距 3
///   = 215dp，加「画面比例 自动」「画质 超清」两个文字菜单 (26+20)*2 = 92dp
///   ⇒ 307dp，而 300dp 屏去掉左右 padding 28dp 只剩 272dp。
/// - app bar 标题块：`RIGHT OVERFLOWED BY 6.4 PIXELS`。app bar 留给 title 的
///   宽度约 136dp，副标题「648人看过 开播53分钟」(12sp) 需要约 142dp。
///
/// 这里用 widget test 钉住：真机逻辑宽 + 最长文案时不得抛 overflow，且降级
/// 不能把功能弄丢（tooltip / 可点区域 / 全部菜单项都在）。
void main() {
  const narrowWidth = 300.0;

  /// 让 `SizedBox(width: ...)` 就是真机逻辑宽：1440 物理 / 4.8 = 300 逻辑。
  Future<void> pumpAtWidth(
    WidgetTester tester,
    Widget child, {
    double width = narrowWidth,
    double dpr = 4.8,
  }) async {
    tester.view.physicalSize = Size(width * dpr, 800);
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: width, child: child),
          ),
        ),
      ),
    );
  }

  LivePlayerBar buildBar({required LiveQuality quality}) {
    return LivePlayerBar(
      // 真机上是 PlayOrPauseButton（宽 42），这里只要同宽的占位。
      playPauseButton: const SizedBox(width: 42, height: 34),
      onRefresh: () {},
      onBlock: () {},
      enableLiveDanmaku: true,
      onToggleDanmaku: () {},
      onDanmakuSetting: () {},
      fit: VideoFitType.contain,
      onFitSelected: (_) {},
      quality: quality,
      qualityList: LiveQuality.values,
      onQualitySelected: (_) {},
      showFullscreen: true,
      isFullScreen: false,
      onToggleFullScreen: () {},
      onSecondaryTapFullScreen: () {},
    );
  }

  group('直播底部控制条', () {
    testWidgets('300dp（真机）：不溢出，全屏按钮在屏内，次要项收进「更多」', (tester) async {
      await pumpAtWidth(tester, buildBar(quality: LiveQuality.origin4K));

      expect(tester.takeException(), isNull);
      // 修复前：`RIGHT OVERFLOWED BY 36 PIXELS`，全屏按钮被挤到屏幕外。
      final fullscreen = tester.getRect(find.byIcon(Icons.fullscreen));
      expect(fullscreen.right, lessThanOrEqualTo(narrowWidth - 14));
      // 文字与图标形态都放不下的两项收进「更多」，功能与 tooltip 仍在。
      expect(find.byTooltip('更多'), findsOneWidget);
      expect(find.byTooltip('屏蔽'), findsNothing);
      expect(find.byTooltip('弹幕设置'), findsNothing);
      // 画质仍然一步可达，当前值在 tooltip 里。
      expect(find.byTooltip('画质：4K 原画'), findsOneWidget);
      expect(find.text('4K 原画'), findsNothing);
      expect(find.byTooltip('刷新'), findsOneWidget);
      // 弹幕开关是开关项，tooltip 写的是「点了会做什么」。
      expect(find.byTooltip('关闭弹幕'), findsOneWidget);
    });

    testWidgets('300dp：「更多」菜单里能拿到被收起的项与全部画面比例', (tester) async {
      await pumpAtWidth(tester, buildBar(quality: LiveQuality.origin4K));

      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('屏蔽'), findsOneWidget);
      expect(find.text('弹幕设置'), findsOneWidget);
      for (final boxFit in VideoFitType.values) {
        expect(
          find.text('画面比例：${boxFit.desc}'),
          findsOneWidget,
          reason: '${boxFit.desc} 不能在降级后丢掉',
        );
      }
    });

    testWidgets('330dp：两个文字菜单降级成图标，tooltip 带当前值', (tester) async {
      await pumpAtWidth(
        tester,
        buildBar(quality: LiveQuality.origin4K),
        width: 330,
      );

      expect(tester.takeException(), isNull);
      expect(find.text('自动'), findsNothing);
      expect(find.text('4K 原画'), findsNothing);
      expect(find.byTooltip('画面比例：自动'), findsOneWidget);
      expect(find.byTooltip('画质：4K 原画'), findsOneWidget);
      // 图标形态还放得下，就不该再收进「更多」。
      expect(find.byTooltip('更多'), findsNothing);
      expect(find.byTooltip('屏蔽'), findsOneWidget);
    });

    testWidgets('480dp（默认显示大小）：文字菜单照常显示', (tester) async {
      await pumpAtWidth(
        tester,
        buildBar(quality: LiveQuality.superHD),
        width: 480,
        dpr: 3,
      );

      expect(tester.takeException(), isNull);
      expect(find.text('自动'), findsOneWidget);
      expect(find.text('超清'), findsOneWidget);
      expect(find.byTooltip('画面比例'), findsOneWidget);
      expect(find.byTooltip('画质'), findsOneWidget);
    });

    testWidgets('跨三档阈值的连续宽度：任何一档都不许溢出', (tester) async {
      for (final width in [
        280.0,
        300.0,
        310.0,
        311.0,
        320.0,
        330.0,
        342.0,
        343.0,
        360.0,
        400.0,
        480.0,
      ]) {
        await pumpAtWidth(
          tester,
          buildBar(quality: LiveQuality.superHD),
          width: width,
        );
        expect(tester.takeException(), isNull, reason: 'width=$width');
        expect(
          tester.getRect(find.byIcon(Icons.fullscreen)).right,
          lessThanOrEqualTo(width - 14),
          reason: 'width=$width 时全屏按钮必须还在屏内',
        );
      }
    });
  });

  group('直播 app bar 标题块', () {
    Widget title({required String watched, required String liveTime}) {
      return LiveRoomTitle(
        avatar: const SizedBox(width: 34, height: 34),
        uname: '阿米特儿',
        onlineWidget: const SizedBox.shrink(),
        watchedWidget: Text(
          watched,
          style: const TextStyle(fontSize: 12, color: Colors.white),
        ),
        timeWidget: Text(
          liveTime,
          style: const TextStyle(fontSize: 12, color: Colors.white),
        ),
      );
    }

    testWidgets('136dp（真机 app bar 留给 title 的宽度）：观看人数完整、开播时长省略', (
      tester,
    ) async {
      await pumpAtWidth(
        tester,
        title(watched: '648人看过', liveTime: '开播53分钟'),
        width: 136,
        dpr: 4.8,
      );

      expect(tester.takeException(), isNull);
      expect(
        tester
            .renderObject<RenderParagraph>(find.text('开播53分钟'))
            .didExceedMaxLines,
        isTrue,
        reason: '时间必须先被省略',
      );
      expect(
        tester
            .renderObject<RenderParagraph>(find.text('648人看过'))
            .didExceedMaxLines,
        isFalse,
        reason: '观看人数优先保证完整',
      );
    });

    testWidgets('480dp：两段都完整显示', (tester) async {
      await pumpAtWidth(
        tester,
        title(watched: '648人看过', liveTime: '开播53分钟'),
        width: 480,
        dpr: 3,
      );

      expect(tester.takeException(), isNull);
      expect(
        tester
            .renderObject<RenderParagraph>(find.text('开播53分钟'))
            .didExceedMaxLines,
        isFalse,
      );
    });
  });
}
