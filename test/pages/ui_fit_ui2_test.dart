import 'dart:io';

import 'package:piliplusplus/common/widgets/svg/play_icon.dart';
import 'package:piliplusplus/main.dart';
import 'package:piliplusplus/models/common/video/base_quality.dart';
import 'package:piliplusplus/models/dynamics/result.dart';
import 'package:piliplusplus/pages/dynamics/widgets/action_panel.dart';
import 'package:piliplusplus/pages/dynamics/widgets/video_panel.dart';
import 'package:piliplusplus/pages/video/download_panel/view.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

/// Batch10 UI-2 排版回归。
///
/// 真机 262 dp 的来源是 App 自己的「界面缩放」：硬件逻辑宽 300 dp，
/// `Pref.uiScale = 1.15` → `ScaledWidgetsFlutterBinding` 把整个坐标系除以
/// uiScale（`main.dart` 的 `MyApp.scaledMediaQuery`），有效宽 300/1.15 ≈ 261 dp。
/// 所以断言按 **(硬件宽, uiScale)** 矩阵走，而不是钉一个固定像素宽：
/// (300,1.15)、(300,1.0)、(360,1.0)、(360,1.3)、(411,1.0)。
///
/// - B02 `CacheQualitySelector`：两个 PopupMenuButton 在 Expanded 内可压缩，
///   有效宽 ≤360 dp 画质降级为 shortDesc，右端不越过屏内可用区。
/// - B08 `videoSeasonWidget` 封面底数字区：Flexible + FittedBox(scaleDown)，
///   窄 tile 下不抛 RenderFlex overflow，PlayIcon 仍在屏内。
/// - B13 `ActionPanel` 三个 TextButton.icon 的 label 单行 ellipsis。
///
/// 阴性对照（去掉修复即变红）：
/// - B02 把两个 PopupMenuButton 的 `Flexible` 去掉 → (300,1.15) 用例 overflow；
/// - B08 把数字区换回裸 Text + Spacer → (300,1.15) 用例 overflow。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-ui2-fit-');
    Hive.init(tempDir.path);
    GStorage.setting = await Hive.openBox<dynamic>('setting');
    GStorage.video = await Hive.openBox<dynamic>('video');
    GStorage.localCache = await Hive.openBox<dynamic>('localCache');
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  /// 模拟一档「硬件宽 + 界面缩放」：
  /// - RenderView 的逻辑约束 = 有效宽（`ScaledWidgetsFlutterBinding` 的
  ///   `devicePixelRatioScaled = dpr * uiScale` 等价物，这里把 dpr 固定为 1
  ///   并把物理宽直接设成有效宽）；
  /// - MediaQuery 用生产同一函数 [MyApp.scaledMediaQuery] 从硬件宽换算，
  ///   保证组件读到的 `size.width` 与布局约束一致。
  Future<double> pumpAtScale(
    WidgetTester tester, {
    required double hardwareWidth,
    required double uiScale,
    required Widget child,
  }) async {
    final effectiveWidth = hardwareWidth / uiScale;
    tester.view.physicalSize = Size(effectiveWidth, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final scaled = MyApp.scaledMediaQuery(
      MediaQueryData(
        size: Size(hardwareWidth, 600),
        devicePixelRatio: 1.0,
      ),
      uiScale,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: scaled,
          child: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: child,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(
      scaled.size.width,
      moreOrLessEquals(effectiveWidth, epsilon: 0.001),
      reason: 'MediaQuery 有效宽与布局约束不同源',
    );
    return effectiveWidth;
  }

  /// 硬件宽 × uiScale 矩阵：前四组是窄档（≤360 有效宽），最后一组是宽档。
  const matrix = <({double hardware, double scale})>[
    (hardware: 300, scale: 1.15),
    (hardware: 300, scale: 1.0),
    (hardware: 360, scale: 1.0),
    (hardware: 360, scale: 1.3),
    (hardware: 411, scale: 1.0),
  ];
  String label(({double hardware, double scale}) c) =>
      '硬件 ${c.hardware}dp × uiScale ${c.scale}（有效 ${(c.hardware / c.scale).toStringAsFixed(1)}dp）';

  group('B02 缓存面板画质/音质行', () {
    Widget harness() => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: CacheQualitySelector(
              quality: VideoQuality.high1080plus,
              audioQuality: AudioQuality.hiRes,
              onQualityChanged: (_) {},
              onAudioQualityChanged: (_) {},
            ),
          ),
          // 生产 _buildHeader 右侧：iconButton(34) + wifi(6 + 20)。
          const SizedBox(width: 34),
          const Padding(
            padding: EdgeInsets.only(left: 6),
            child: Icon(Icons.wifi, size: 20),
          ),
        ],
      ),
    );

    Future<void> expectFits(
      WidgetTester tester,
      ({double hardware, double scale}) c,
    ) async {
      final width = await pumpAtScale(
        tester,
        hardwareWidth: c.hardware,
        uiScale: c.scale,
        child: harness(),
      );
      final scene = label(c);
      expect(
        tester.takeException(),
        isNull,
        reason: 'B02 $scene：不应有 RenderFlex overflow',
      );
      // 画质/音质两个选择器都必须在右侧固定区之前结束。
      final availableRight = width - 16 - 34 - 6 - 20;
      for (final finder in [
        find.byType(PopupMenuButton<VideoQuality>),
        find.byType(PopupMenuButton<AudioQuality>),
      ]) {
        expect(
          tester.getRect(finder).right,
          lessThanOrEqualTo(availableRight + 0.01),
          reason: 'B02 $scene：选择器越过可用右边界 $availableRight',
        );
      }
    }

    for (final c in matrix) {
      testWidgets('${label(c)}：无溢出、右端在界内', (tester) async {
        await expectFits(tester, c);
        final effective = c.hardware / c.scale;
        expect(
          find.text(
            effective <= 360
                ? VideoQuality.high1080plus.shortDesc
                : VideoQuality.high1080plus.desc,
          ),
          findsOneWidget,
          reason: 'B02 ${label(c)}：画质文案降级不符合有效宽分档',
        );
        // 有效宽 ≤320 dp 时标签收起，名称由 tooltip 提供。
        final labelFinder = find.text('画质');
        final hideLabels = effective <= 320;
        expect(
          labelFinder,
          hideLabels ? findsNothing : findsOneWidget,
          reason: 'B02 ${label(c)}：标签降级不符合有效宽分档',
        );
        expect(find.text('音质'), hideLabels ? findsNothing : findsOneWidget);
        expect(find.byTooltip('画质'), findsOneWidget);
        expect(find.byTooltip('音质'), findsOneWidget);
      });
    }
  });

  group('B08 动态卡封面底数字区', () {
    DynamicItemModel buildItem() => DynamicItemModel.fromJson({
      'type': 'DYNAMIC_TYPE_AV',
      'modules': {
        'module_stat': {
          'forward': {'count': 99999000},
          'comment': {'count': 99999000},
          'like': {'count': 99999000, 'status': false},
        },
        'module_dynamic': {
          'major': {
            'archive': {
              'cover': '',
              'duration_text': '12:34',
              'stat': {'play': '99999000', 'danmaku': '99999000'},
              'title': '标题',
            },
          },
        },
      },
    });

    Widget harness(DynamicItemModel item) => SizedBox(
      width: double.infinity,
      child: Builder(
        builder: (context) => videoSeasonWidget(
          context,
          floor: 1,
          theme: Theme.of(context),
          item: item,
          isSave: false,
          isDetail: false,
        ),
      ),
    );

    for (final c in matrix) {
      testWidgets('${label(c)}：无溢出且数字区仍可见', (tester) async {
        final width = await pumpAtScale(
          tester,
          hardwareWidth: c.hardware,
          uiScale: c.scale,
          child: harness(buildItem()),
        );
        final scene = label(c);
        expect(
          tester.takeException(),
          isNull,
          reason: 'B08 $scene：数字区不应把 PlayIcon 顶出卡片',
        );
        final playIcon = tester.getRect(find.byType(PlayIcon));
        expect(
          playIcon.right,
          lessThanOrEqualTo(width + 0.01),
          reason: 'B08 $scene：PlayIcon right=${playIcon.right} 越界',
        );
        expect(find.text('9999.9万播放'), findsOneWidget);
        expect(find.text('9999.9万弹幕'), findsOneWidget);
      });
    }
  });

  group('B13 动态卡底部三按钮', () {
    DynamicItemModel buildItem() => DynamicItemModel.fromJson({
      'modules': {
        'module_stat': {
          'forward': {'count': 99999000},
          'comment': {'count': 99999000},
          'like': {'count': 99999000, 'status': false},
        },
      },
    });

    for (final c in matrix) {
      testWidgets('${label(c)}：无溢出且 label 单行 ellipsis', (tester) async {
        final width = await pumpAtScale(
          tester,
          hardwareWidth: c.hardware,
          uiScale: c.scale,
          child: ActionPanel(item: buildItem()),
        );
        final scene = label(c);
        expect(
          tester.takeException(),
          isNull,
          reason: 'B13 $scene：三按钮不应 RenderFlex overflow',
        );
        final buttons = find.byType(TextButton);
        expect(buttons, findsNWidgets(3));
        for (var i = 0; i < 3; i++) {
          final rect = tester.getRect(buttons.at(i));
          expect(
            rect.right,
            lessThanOrEqualTo(width + 0.01),
            reason: 'B13 $scene：按钮 $i right=${rect.right} 越界',
          );
        }
        // 大数字必须单行省略，不能折成两行撑高按钮。
        final labelFinder = find.text('9999.9万');
        expect(labelFinder, findsNWidgets(3));
        for (final element in labelFinder.evaluate()) {
          final text = element.widget as Text;
          expect(text.maxLines, 1);
          expect(text.overflow, TextOverflow.ellipsis);
        }
      });
    }
  });
}
