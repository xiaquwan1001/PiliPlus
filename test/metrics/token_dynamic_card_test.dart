import 'dart:io';

import 'package:piliplusplus/common/style/app_metrics.dart';
import 'package:piliplusplus/common/widgets/content_scaler.dart';
import 'package:piliplusplus/common/widgets/svg/play_icon.dart';
import 'package:piliplusplus/main.dart' show MyApp;
import 'package:piliplusplus/models/dynamics/result.dart';
import 'package:piliplusplus/models_new/download/bili_download_entry_info.dart';
import 'package:piliplusplus/pages/common/multi_select/base.dart';
import 'package:piliplusplus/pages/download/detail/widgets/item.dart';
import 'package:piliplusplus/pages/dynamics/widgets/action_panel.dart';
import 'package:piliplusplus/pages/dynamics/widgets/video_panel.dart';
import 'package:piliplusplus/services/download/download_service.dart';
import 'package:piliplusplus/utils/extension/num_ext.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

/// Batch12 L-token2 —— 动态卡家族（`ActionPanel` / `videoSeasonWidget` /
/// 下载详情项 `DetailItem`）迁到 [AppMetrics] token 的门禁。
///
/// 口径沿用 `test/pages/ui_fit_ui2_test.dart` 与 `ui_fit_ui3_test.dart`：
/// 行宽 = 硬件逻辑宽（方案 A 起 `uiScale` 不再进布局约束，只经
/// `ContentScaleScope` 下发给内容面），越界矩阵取硬件宽 300 / 360 两档，
/// 另外用 `contentScale` 1.0 / 1.15 两档证明交互层尺寸不随它变。
///
/// 三条断言组：
/// (a) 三件组件在矩阵三档下 build 无异常（无 `RenderFlex overflowed`）；
/// (b) 交互层尺寸不随内容缩放变化：同一布局宽下 `contentScale` 1.0 / 1.15 的按钮
///     占位宽逐位相等，图标足迹与按钮高度也逐位相等；
/// (c) 源码层：三个文件内不再出现被迁移的字面量（不允许迁移回退成硬编码）。
///
/// 阴性对照（本 lane 在 `nc/b12-token2` 上实跑，见 REPORT-L-token2.md）：
/// - `nc/b12-token2-a`：把 `action_panel.dart` 的图标改回 `size: 16` ⇒
///   「源码层」用例变红；
/// - `nc/b12-token2-b`：把 `AppMetrics.iconXs` 改回恒 16（不分紧凑档）⇒
///   「紧凑档 token」用例变红。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-token2-');
    Hive.init(tempDir.path);
    // NetworkImgLayer 的静态字段与 Pref 读 setting box；这里只备必要两个。
    GStorage.setting = await Hive.openBox<dynamic>('setting');
    GStorage.video = await Hive.openBox<dynamic>('video');
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  /// `ActionPanel` 用到的统计字段（大数字，避免「文案太短看不见折叠」）。
  DynamicItemModel statItem() => DynamicItemModel.fromJson({
    'modules': {
      'module_stat': {
        'forward': {'count': 99999000},
        'comment': {'count': 99999000},
        'like': {'count': 99999000, 'status': false},
      },
    },
  });

  DynamicItemModel videoItem() => DynamicItemModel.fromJson({
    'type': 'DYNAMIC_TYPE_AV',
    'modules': {
      'module_stat': {
        'forward': {'count': 1},
        'comment': {'count': 1},
        'like': {'count': 1, 'status': false},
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

  BiliDownloadEntryInfo downloadEntry() {
    final entry = BiliDownloadEntryInfo(
      isCompleted: false,
      totalBytes: 567800000,
      downloadedBytes: 123400000,
      title: 'title',
      cover: '',
      preferedVideoQuality: 80,
      guessedTotalBytes: 567800000,
      totalTimeMilli: 0,
      danmakuCount: 0,
      avid: 1,
      bvid: 'BV1',
    );
    // `entryDirPath`/`pageDirPath` 生产里由下载目录回填；build 会拼封面路径。
    entry
      ..entryDirPath = tempDir.path
      ..pageDirPath = tempDir.path;
    return entry;
  }

  Widget actionPanel() => ActionPanel(item: statItem());

  Widget videoPanel() => Builder(
    builder: (context) => videoSeasonWidget(
      context,
      floor: 1,
      theme: Theme.of(context),
      item: videoItem(),
      isSave: false,
      isDetail: false,
    ),
  );

  /// 下载详情项在 SliverGrid 里行高由 gridDelegate 定（~80 dp），
  /// 宽度铺满一行——这里照这个约束给 SizedBox，免得 AspectRatio 拿无界高。
  Widget downloadItem() => SizedBox(
    width: double.infinity,
    height: 80,
    child: DetailItem(
      entry: downloadEntry(),
      downloadService: DownloadService(),
      showTitle: true,
      controller: _FakeMultiSelect(),
    ),
  );

  group('(a) 三件组件在越界矩阵下无溢出', () {
    const matrix = <(double, double)>[(300, 1.0), (300, 1.15), (360, 1.5)];
    String label((double, double) c) =>
        '硬件 ${c.$1}dp × contentScale ${c.$2}';

    for (final c in matrix) {
      testWidgets('${label(c)}：ActionPanel 三按钮不溢出且触控靶 ≥48', (tester) async {
        await pumpAtScale(
          tester,
          hardwareWidth: c.$1,
          uiScale: c.$2,
          child: actionPanel(),
        );
        expect(
          tester.takeException(),
          isNull,
          reason: '${label(c)}：ActionPanel 不应 RenderFlex overflow',
        );
        final buttons = find.byType(TextButton);
        expect(buttons, findsNWidgets(3));
        for (var i = 0; i < 3; i++) {
          final size = tester.getSize(buttons.at(i));
          // 竖向触控靶是硬约束（AppMetrics.targetMin），横向由 token 收紧。
          expect(
            size.height,
            greaterThanOrEqualTo(AppMetrics.targetMin),
            reason: '${label(c)}：按钮 $i 高 ${size.height} < targetMin',
          );
        }
        // 大数字必须单行 ellipsis，不能折行把按钮撑高。
        expect(find.text('9999.9万'), findsNWidgets(3));
        for (final element in find.text('9999.9万').evaluate()) {
          final text = element.widget as Text;
          expect(text.maxLines, 1);
          expect(text.overflow, TextOverflow.ellipsis);
        }
      });

      testWidgets('${label(c)}：videoSeasonWidget 数字区不越界', (tester) async {
        final width = await pumpAtScale(
          tester,
          hardwareWidth: c.$1,
          uiScale: c.$2,
          child: videoPanel(),
        );
        expect(
          tester.takeException(),
          isNull,
          reason: '${label(c)}：封面底数字区不应溢出',
        );
        expect(
          tester.getRect(find.byType(PlayIcon)).right,
          lessThanOrEqualTo(width + 0.01),
          reason: '${label(c)}：PlayIcon 被顶出卡片',
        );
        expect(find.text('9999.9万播放'), findsOneWidget);
        expect(find.text('9999.9万弹幕'), findsOneWidget);
      });

      testWidgets('${label(c)}：下载详情项状态行不溢出不裁切', (tester) async {
        final width = await pumpAtScale(
          tester,
          hardwareWidth: c.$1,
          uiScale: c.$2,
          child: downloadItem(),
        );
        expect(
          tester.takeException(),
          isNull,
          reason: '${label(c)}：DetailItem 不应溢出（B07 状态行/封面行）',
        );
        // 状态文案与已下/总量都必须真的渲染出来（不是被 Stack 裁掉）。
        final entry = downloadEntry();
        expect(find.text(DownloadStatus.wait.message), findsOneWidget);
        expect(
          find.text(
            '${entry.downloadedBytes.formatSize}/${entry.totalBytes.formatSize}',
          ),
          findsOneWidget,
        );
        expect(
          tester.getRect(find.byType(LinearProgressIndicator)).right,
          lessThanOrEqualTo(width + 0.01),
          reason: '${label(c)}：进度条右端越界',
        );
      });
    }
  });

  group('(b) 交互层尺寸不随 uiScale 变化', () {
    /// `ActionPanel` 的三个按钮被 `Expanded` 拉成等分卡宽，占位宽只能在同一
    /// 条布局宽下比较：这里把卡片钉成 240 dp 槽（300 dp 屏装得下），
    /// 两档只差 `contentScale` 这一个变量。
    testWidgets('同一 240 dp 卡槽内 contentScale 1.0 与 1.15 的按钮宽逐位相等', (
      tester,
    ) async {
      Future<List<double>> widths(double uiScale) async {
        await pumpAtScale(
          tester,
          hardwareWidth: 300,
          uiScale: uiScale,
          child: SizedBox(width: 240, height: 80, child: actionPanel()),
        );
        final buttons = find.byType(TextButton);
        return [
          for (var i = 0; i < 3; i++) tester.getSize(buttons.at(i)).width,
        ];
      }

      final w10 = await widths(1.0);
      final w115 = await widths(1.15);
      expect(w115, w10, reason: '按钮占位宽随内容缩放变了：$w10 vs $w115');
    });

    testWidgets('contentScale 1.0 与 1.15：图标足迹与按钮高度逐位相等', (tester) async {
      Future<(double, List<double>)> measure(double uiScale) async {
        await pumpAtScale(
          tester,
          hardwareWidth: 300,
          uiScale: uiScale,
          child: actionPanel(),
        );
        final buttons = find.byType(TextButton);
        // 评论按钮的图标（迁移后的交互层足迹）。
        final iconWidth = tester
            .getSize(find.byIcon(FontAwesomeIcons.comment))
            .width;
        final heights = [
          for (var i = 0; i < 3; i++) tester.getSize(buttons.at(i)).height,
        ];
        return (iconWidth, heights);
      }

      final (icon10, h10) = await measure(1.0);
      final (icon115, h115) = await measure(1.15);
      expect(icon115, icon10, reason: '图标足迹随内容缩放变了：$icon10 vs $icon115');
      expect(h115, h10, reason: '按钮高度随内容缩放变了：$h10 vs $h115');
      // 图标读的是紧凑档 token（300 dp < 320 紧凑阈值）。
      expect(
        icon10,
        AppMetrics.iconXs(tester.element(find.byType(TextButton).first)),
      );
    });

    testWidgets('紧凑档 token：(300,1.15) iconXs/spaceM 取紧凑值，(360,1.0) 取正常值', (
      tester,
    ) async {
      late double compactIconXs;
      late double compactSpaceM;
      await pumpAtScale(
        tester,
        hardwareWidth: 300,
        uiScale: 1.15,
        child: Builder(
          builder: (context) {
            compactIconXs = AppMetrics.iconXs(context);
            compactSpaceM = AppMetrics.spaceM(context);
            return const SizedBox.shrink();
          },
        ),
      );
      expect(compactIconXs, 14.0, reason: '紧凑档 iconXs 应为 14');
      expect(compactSpaceM, 8.0, reason: '紧凑档 spaceM 应为 8');

      late double normalIconXs;
      late double normalSpaceM;
      await pumpAtScale(
        tester,
        hardwareWidth: 360,
        uiScale: 1.0,
        child: Builder(
          builder: (context) {
            normalIconXs = AppMetrics.iconXs(context);
            normalSpaceM = AppMetrics.spaceM(context);
            return const SizedBox.shrink();
          },
        ),
      );
      expect(normalIconXs, 16.0, reason: '正常档 iconXs 应为 16');
      expect(normalSpaceM, 12.0, reason: '正常档 spaceM 应为 12');
    });
  });

  group('(c) 源码层：被迁移的字面量不得回流', () {
    String read(String path) => File(path).readAsStringSync();

    test('action_panel.dart 图标尺寸读 AppMetrics.iconXs，不留 size: 16', () {
      final src = read('lib/pages/dynamics/widgets/action_panel.dart');
      expect(
        RegExp(r'size:\s*16\b').hasMatch(src),
        isFalse,
        reason: '三处图标应读 AppMetrics.iconXs(context)，不得保留字面量 16',
      );
      expect(src, contains('AppMetrics.iconXs(context)'));
      expect(src.contains('uiScale'), isFalse);
    });

    test('video_panel.dart 封面底间距读 token，不留 fromLTRB(10,...)/top 8.0', () {
      final src = read('lib/pages/dynamics/widgets/video_panel.dart');
      expect(
        RegExp(r'fromLTRB\(\s*\d').hasMatch(src),
        isFalse,
        reason: 'PBadge/数字区内边距应读 AppMetrics.spaceS，不得保留字面量',
      );
      expect(RegExp(r'top:\s*8\.0').hasMatch(src), isFalse);
      expect(RegExp(r'right:\s*10\.0').hasMatch(src), isFalse);
      expect(src.contains('uiScale'), isFalse);
    });

    test('item.dart 下载项间距读 token，不留 vertical: 5/spacing: 10/spacing: 5', () {
      final src = read('lib/pages/download/detail/widgets/item.dart');
      expect(RegExp(r'vertical:\s*5\b').hasMatch(src), isFalse);
      expect(RegExp(r'spacing:\s*10\b').hasMatch(src), isFalse);
      expect(RegExp(r'spacing:\s*5\b').hasMatch(src), isFalse);
      expect(src, contains('AppMetrics.spaceM(context)'));
      expect(src, contains('AppMetrics.spaceXs(context)'));
      expect(src.contains('uiScale'), isFalse);
    });
  });
}

/// 把测试表面钉成硬件逻辑宽：dpr=1、物理宽=布局宽，
/// MediaQuery 走生产同一个 `MyApp.contentMediaQuery`（与
/// `test/metrics/interaction_scale_test.dart` 同源）；内容缩放只经
/// `ContentScaleScope` 下发，不进布局约束。
Future<double> pumpAtScale(
  WidgetTester tester, {
  required double hardwareWidth,
  required double uiScale,
  required Widget child,
}) async {
  tester.view.physicalSize = Size(hardwareWidth, 600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final content = MyApp.contentMediaQuery(
    MediaQueryData(size: Size(hardwareWidth, 600), devicePixelRatio: 1.0),
  );
  await tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: content,
        child: ContentScaleScope(
          scale: uiScale,
          child: Scaffold(
            body: Align(alignment: Alignment.topLeft, child: child),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return hardwareWidth;
}

/// `DetailItem` 只读 `enableMultiSelect` 与 `onSelect` 回调；这里给空实现。
class _FakeMultiSelect implements MultiSelectBase<MultiSelectData> {
  @override
  final RxBool enableMultiSelect = false.obs;

  @override
  int get checkedCount => 0;

  @override
  void handleSelect({bool checked = false, bool disableSelect = true}) {}

  @override
  void onRemove() {}

  @override
  void onSelect(MultiSelectData item) {}
}
