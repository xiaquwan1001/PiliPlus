import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:piliplusplus/common/style/app_metrics.dart';
import 'package:piliplusplus/main.dart';
import 'package:piliplusplus/pages/dynamics_create/view.dart';
import 'package:piliplusplus/pages/episode_panel/view.dart';
import 'package:piliplusplus/pages/mine/view.dart';
import 'package:piliplusplus/pages/whisper/view.dart';
import 'package:piliplusplus/utils/date_utils.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:piliplusplus/utils/storage_key.dart';
import 'package:hive_ce/hive.dart';

/// Batch12 L-ui4：四条排版缺陷（A3 / B10 / B11 / B12）的收敛回归。
///
/// 用户真机（adb 实测 `wm size` 1440x3168 / Override density 768 ⇒ dpr 4.8
/// ⇒ 硬件逻辑宽 300 dp）。方案 A 起 uiScale 不再进布局：任意界面缩放下
/// 布局宽就是硬件宽（300 dp 仍是 300 dp），上游按 360 dp 设计的固定宽 Row
/// 在 300 dp 档溢出。矩阵取 `uiScale ∈ {1.0, 1.15}` × 硬件宽 {300,360}，
/// 主档 (300,1.0)/(300,1.15)（后者验「同一布局宽、不同物理密度逐位一致」）。
///
/// 断言口径：`tester.takeException()` 判空（RenderFlex overflow 会以异常
/// 形式出现在这里）+ 目标行右边界不越过有效宽 + 被压缩的入口仍可见/可从
/// 「更多」菜单进入。真实页面依赖 gRPC/Hive 无法直接泵，因此用生产代码里
/// 抽出的公开 widget + 同宽替身（沿用
/// `test/pages/reply_action_bar_overflow_test.dart` 的做法）。
///
/// 阴性对照（nc/b12-ui4）：把 `PublishTimeRow` 的 `Flexible` 去掉、
/// `MineHeaderActions` 回到不压缩的固定 7 入口 → (300,1.0)/(300,1.15) 档
/// 本文件以 RenderFlex overflow 变红。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Batch11 M2 后 `isCompactLayout` 会读 `Pref.compactMode` ⇒ 必须先注入
  // Hive 静态箱，否则各 pump 档位在 `AppMetrics` 里抛 LateInitializationError。
  late FakeBox<dynamic> settingBox;
  setUpAll(() {
    settingBox = FakeBox<dynamic>('setting');
    GStorage.setting = settingBox;
  });
  setUp(() {
    settingBox.data.clear();
  });

  /// 在「硬件宽 × 界面缩放」档下泵 [child]。
  ///
  /// 方案 A 口径（与 `content_scaler_test.pumpAtHardware`、`interaction_scale_test`
  /// 一致）：`physicalSize = 硬件宽 × uiScale`、`dpr = uiScale` ⇒ 逻辑约束 =
  /// 硬件宽；MediaQuery 走生产同一函数 [MyApp.contentMediaQuery]（不改 `size`）。
  /// 因此**布局有效宽 = 硬件宽**，uiScale 只改变物理表面密度。不要再改用
  /// `MyApp.scaledMediaQuery`（已退役的「size ÷ uiScale」坐标系）。
  Future<void> pumpAtScale(
    WidgetTester tester,
    Widget child, {
    required double hardwareWidth,
    required double uiScale,
    double height = 640,
    TextScaler? textScaler,
  }) async {
    tester.view.physicalSize = Size(hardwareWidth * uiScale, height * uiScale);
    tester.view.devicePixelRatio = uiScale;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MyApp.contentMediaQuery(
            MediaQueryData(
              size: Size(hardwareWidth, height),
              devicePixelRatio: uiScale,
            ),
            textScaler: textScaler,
          ),
          child: Scaffold(
            body: Align(alignment: Alignment.topLeft, child: child),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  // ---------------------------------------------------------------------------
  // A3 · 发布页「定时发布 + 回复选项/私密」行
  // ---------------------------------------------------------------------------
  group('A3 定时发布行', () {
    final publishTime = DateTime(2026, 12, 12, 18, 30);
    final publishTimeText = DateFormatUtils.longFormatD.format(publishTime);

    /// 右列开关的同宽替身（生产侧是 `PopupMenuButton` + 图标 + 文案，宽度
    /// 由内容决定，实测 ≈=76~108 dp）。
    Widget optionRow(String label) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: const TextStyle(height: 1)),
        const Icon(Icons.keyboard_arrow_right, size: 20),
      ],
    );

    Widget publishRow({DateTime? time}) => PublishTimeRow(
      pubTime: PublishTimeButton(
        publishTime: time,
        enabled: true,
        onPick: () {},
        onClear: () {},
      ),
      replyOption: optionRow('回复选项'),
      privateOption: optionRow('仅自己可见'),
    );

    Future<void> expectFits(
      WidgetTester tester, {
      required double hardwareWidth,
      required double uiScale,
    }) async {
      await pumpAtScale(
        tester,
        publishRow(time: publishTime),
        hardwareWidth: hardwareWidth,
        uiScale: uiScale,
      );
      final effectiveWidth = hardwareWidth;
      final scene =
          'A3 (硬件 ${hardwareWidth}dp / uiScale $uiScale，布局宽 '
          '${effectiveWidth.toStringAsFixed(1)}dp)';

      expect(
        tester.takeException(),
        isNull,
        reason: '$scene：不应有 RenderFlex overflow',
      );

      final rowRect = tester.getRect(find.byType(PublishTimeRow));
      expect(
        rowRect.right,
        lessThanOrEqualTo(effectiveWidth + 0.5),
        reason: '$scene：行右边界 ${rowRect.right} 越过有效宽',
      );

      // 日期文本必须兜住：单行 + ellipsis（不是把整颗按钮顶出屏）。
      final label = tester.widget<Text>(find.text(publishTimeText));
      expect(label.maxLines, 1, reason: '$scene：日期应单行');
      expect(
        label.overflow,
        TextOverflow.ellipsis,
        reason: '$scene：日期应 ellipsis',
      );

      // 右列两个开关是功能入口，不能被压没。
      expect(find.text('回复选项'), findsOneWidget, reason: '$scene：回复选项入口必须在');
      expect(find.text('仅自己可见'), findsOneWidget, reason: '$scene：私密开关必须在');
    }

    testWidgets('(300, 1.0) 主要档：不溢出、日期 ellipsis、右列开关在', (tester) async {
      await expectFits(tester, hardwareWidth: 300, uiScale: 1.0);
    });

    testWidgets('(300, 1.15) 主要档（用户真机态）：不溢出、日期 ellipsis', (tester) async {
      await expectFits(tester, hardwareWidth: 300, uiScale: 1.15);
    });

    testWidgets('(360, 1.0) 正对照：不溢出', (tester) async {
      await expectFits(tester, hardwareWidth: 360, uiScale: 1.0);
    });

    testWidgets('(300, 1.15) 未设定时：不溢出、「定时发布」在', (tester) async {
      await pumpAtScale(
        tester,
        publishRow(),
        hardwareWidth: 300,
        uiScale: 1.15,
      );
      expect(tester.takeException(), isNull, reason: '未设定时态不应溢出');
      expect(find.text('定时发布'), findsOneWidget);
    });
  });

  // ---------------------------------------------------------------------------
  // B10 · 我的页 AppBar 右侧入口
  // ---------------------------------------------------------------------------
  group('B10 我的页 AppBar', () {
    /// 未登录态可见入口（上游比这多一个「消息」角标入口，这里用 pinned 替代）。
    List<MineHeaderAction> actions() => [
      for (final tooltip in [
        '搜索',
        '评论记录',
        '进入无痕模式',
        '切换账号',
        '切换主题',
        '设置',
      ])
        MineHeaderAction(
          icon: const Icon(Icons.circle_outlined, size: 20),
          tooltip: tooltip,
          onPressed: () {},
        ),
    ];

    Widget header({int count = 6, bool withPinned = true}) => MineHeaderActions(
      showBackBtn: true,
      pinned: withPinned ? const Icon(Icons.notifications_none) : null,
      actions: actions().take(count).toList(),
    );

    Future<void> expectNoOverflow(
      WidgetTester tester, {
      required double hardwareWidth,
      required double uiScale,
      int count = 6,
    }) async {
      await pumpAtScale(
        tester,
        header(count: count),
        hardwareWidth: hardwareWidth,
        uiScale: uiScale,
      );
      final effectiveWidth = hardwareWidth;
      final scene =
          'B10 (硬件 ${hardwareWidth}dp / uiScale $uiScale，布局宽 '
          '${effectiveWidth.toStringAsFixed(1)}dp)';
      expect(
        tester.takeException(),
        isNull,
        reason: '$scene：不应有 RenderFlex overflow',
      );
      // BackButton 预算（48 + 4）由 widget 自己扣，右槽位必须留在屏内。
      final rect = tester.getRect(find.byType(MineHeaderActions));
      expect(
        rect.right,
        lessThanOrEqualTo(effectiveWidth + 0.5),
        reason: '$scene：入口行右边界 ${rect.right} 越过有效宽',
      );
    }

    testWidgets('(300, 1.0) 主要档：不溢出、多余入口收进「更多」', (tester) async {
      await expectNoOverflow(tester, hardwareWidth: 300, uiScale: 1.0);
      expect(find.byTooltip('更多'), findsOneWidget, reason: '300 dp 下必须出现「更多」');
      // 「设置」是最高频末位入口，300 dp 下就该被收进菜单。
      expect(find.byTooltip('设置'), findsNothing, reason: '300 dp 下应已收进「更多」');
      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      expect(find.text('设置'), findsOneWidget, reason: '「更多」菜单里应能进入设置');
      expect(find.text('切换主题'), findsOneWidget);
    });

    testWidgets('(300, 1.15) 主要档（用户真机态）：直出 3 项、其余仍可从「更多」进入', (
      tester,
    ) async {
      await expectNoOverflow(
        tester,
        hardwareWidth: 300,
        uiScale: 1.15,
      );
      expect(find.byTooltip('更多'), findsOneWidget);
      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      // 方案 A 口径：300 dp 硬件宽在 uiScale 1.15 下仍是 300 dp 布局宽（紧凑档 32/12）：
      // tail 4 + 5 槽位 × 32 + 4 × 12 = 212 ≤ avail 248；6 槽位 = 256 > 248
      // ⇒ 直出前 3 个（搜索/评论记录/进入无痕模式），末 3 个从「更多」进入。
      for (final tooltip in ['切换账号', '切换主题', '设置']) {
        expect(
          find.text(tooltip),
          findsOneWidget,
          reason: '300 dp 下「$tooltip」应可从「更多」进入',
        );
      }
    });

    testWidgets('(360, 1.0) 正对照：7 个入口全直出、不出「更多」', (tester) async {
      await expectNoOverflow(tester, hardwareWidth: 360, uiScale: 1.0);
      expect(
        find.byTooltip('更多'),
        findsNothing,
        reason:
            '360 dp 常规档下 6×(36+8) + 36 + 4 留白 + 56 BackButton 预算 = 360，'
            '应 7 个入口全直出（B10 残余已收口）',
      );
      expect(
        find.byIcon(Icons.notifications_none),
        findsOneWidget,
        reason: '常驻消息入口应直出',
      );
      for (final tooltip in actions().map((e) => e.tooltip)) {
        expect(find.byTooltip(tooltip), findsOneWidget, reason: '$tooltip 应直出');
      }
      // 与下面「强制紧凑 @ (360,1.0)」的 32 dp 断言成对：常规档占位宽 36。
      expect(
        tester.getSize(find.byTooltip('搜索')).width,
        36.0,
        reason: '360 dp 常规档应走 36 dp 占位宽（紧凑档 32）',
      );

      // 直出顺序（常驻 + 6 入口）内，相邻可点中心距必须 ≥44 dp。
      final centers = <double>[
        tester.getRect(find.byIcon(Icons.notifications_none)).center.dx,
        for (final tooltip in actions().map((e) => e.tooltip))
          tester.getRect(find.byTooltip(tooltip)).center.dx,
      ];
      for (var i = 1; i < centers.length; i++) {
        expect(
          centers[i] - centers[i - 1],
          greaterThanOrEqualTo(44.0),
          reason:
              '第 $i 与第 ${i + 1} 个入口中心距 '
              '${centers[i] - centers[i - 1]} dp < 44 dp',
        );
      }
    });

    // Batch13 复核 P1-1：M2 引入的强制档轴必须进排版回归矩阵，否则
    // 「强制紧凑/常规 × 窄宽」的交互无人覆盖（合批时 16 例就是这样红的）。
    testWidgets('强制紧凑 @ (360, 1.0)：紧凑 token 32 生效、6 入口全直出、不溢出', (tester) async {
      settingBox.data[SettingBoxKey.compactMode] = true;
      await expectNoOverflow(tester, hardwareWidth: 360, uiScale: 1.0);
      // P1-1：360 dp 自动档本就是常规档（36/8），所以「6 入口全直出、无更多」
      // 在 `isCompactLayout` 忽略 override 时同样绿。必须直接断言紧凑占位宽
      // 32（常规 36），该用例才真正检验「强制紧凑」。
      expect(
        tester.getSize(find.byTooltip('搜索')).width,
        32.0,
        reason: '强制紧凑档必须走 32 dp 占位宽（常规档 36）',
      );
      expect(
        AppMetrics.iconButton(tester.element(find.byTooltip('搜索'))),
        32.0,
        reason: 'AppMetrics 反查档位应为紧凑 token',
      );
      // 紧凑档 iconButton=32 / gap=12（两者之和恒为 44）、tail=4：360 dp 下 6 入口全直出。
      for (final tooltip in ['搜索', '评论记录', '进入无痕模式', '切换账号', '切换主题', '设置']) {
        expect(find.byTooltip(tooltip), findsOneWidget, reason: '$tooltip 应直出');
      }
      expect(find.byTooltip('更多'), findsNothing);
    });

    testWidgets('强制常规 @ (300, 1.15)：常规 token 36 生效、直出 3 项、其余收「更多」', (
      tester,
    ) async {
      settingBox.data[SettingBoxKey.compactMode] = false;
      await expectNoOverflow(
        tester,
        hardwareWidth: 300,
        uiScale: 1.15,
      );
      // 自动档在 300 dp 是紧凑 32；强制常规必须翻成 36/8。
      expect(
        tester.getSize(find.byTooltip('搜索')).width,
        36.0,
        reason: '强制常规档必须走 36 dp 占位宽（自动档 300 dp 是 32）',
      );
      // 300 dp 常规档预算：tail 4 + 5 槽位 × 36 + 4 × 8 = 216 ≤ avail 248，
      // 6 槽位 = 260 > 248 ⇒ 直出前 3 个。
      expect(find.byTooltip('搜索'), findsOneWidget);
      expect(find.byTooltip('评论记录'), findsOneWidget);
      expect(find.byTooltip('进入无痕模式'), findsOneWidget);
      for (final tooltip in ['切换账号', '切换主题', '设置']) {
        expect(
          find.byTooltip(tooltip),
          findsNothing,
          reason: '强制常规档 300 dp 下「$tooltip」应收进「更多」',
        );
      }
      expect(find.byTooltip('更多'), findsOneWidget);
    });

    testWidgets('入口数坐得下时不出「更多」菜单（不做无谓压缩）', (tester) async {
      await expectNoOverflow(
        tester,
        hardwareWidth: 360,
        uiScale: 1.0,
        count: 4,
      );
      expect(find.byTooltip('更多'), findsNothing, reason: '4 个入口在 360 dp 下应全直出');
      for (final tooltip in ['搜索', '评论记录', '进入无痕模式', '切换账号']) {
        expect(find.byTooltip(tooltip), findsOneWidget);
      }
    });

    testWidgets('无圆标常驻入口时预算不被白占（pinned 为空）', (tester) async {
      await pumpAtScale(
        tester,
        header(count: 3, withPinned: false),
        hardwareWidth: 300,
        uiScale: 1.0,
      );
      expect(tester.takeException(), isNull);
      for (final tooltip in ['搜索', '评论记录', '进入无痕模式']) {
        expect(find.byTooltip(tooltip), findsOneWidget);
      }
      expect(find.byTooltip('更多'), findsNothing);
    });
  });

  // ---------------------------------------------------------------------------
  // B11 · 选集面板工具栏
  // ---------------------------------------------------------------------------
  group('B11 选集工具栏', () {
    List<EpisodeToolbarAction> leading() => [
      for (final tooltip in ['订阅', '跳至顶部', '跳至底部', '跳至当前', '倒序播放'])
        EpisodeToolbarAction(
          icon: Icons.sort,
          tooltip: tooltip,
          onPressed: () {},
        ),
    ];

    List<EpisodeToolbarAction> trailing() => [
      EpisodeToolbarAction(
        icon: Icons.sort,
        tooltip: '倒序',
        onPressed: () {},
      ),
      EpisodeToolbarAction(
        icon: Icons.close,
        tooltip: '关闭',
        onPressed: () {},
      ),
    ];

    Widget sidebar(double width) => SizedBox(
      width: width,
      child: EpisodeToolbar(
        isSidePanel: true,
        title: null,
        leading: leading(),
        trailing: [
          EpisodeToolbarAction(
            icon: Icons.sort,
            tooltip: '倒序',
            onPressed: () {},
          ),
        ],
        borderColor: const Color(0xFF000000),
      ),
    );

    Widget fullscreen() => EpisodeToolbar(
      isSidePanel: false,
      title: '选集',
      leading: leading(),
      trailing: trailing(),
      borderColor: const Color(0xFF000000),
    );

    testWidgets('侧栏 216 dp（横向三分栏实测档）：不溢出且入口全可达', (tester) async {
      await pumpAtScale(
        tester,
        sidebar(216),
        hardwareWidth: 360,
        uiScale: 1.0,
      );
      expect(tester.takeException(), isNull, reason: '侧栏 216 dp 不应溢出');
      final rect = tester.getRect(find.byType(EpisodeToolbar));
      expect(rect.right, lessThanOrEqualTo(216 + 0.5));
      expect(find.byTooltip('倒序'), findsOneWidget, reason: '常驻排序入口必须在');
      expect(find.byTooltip('更多'), findsOneWidget, reason: '216 dp 下必须出现「更多」');
      // 余量：216 dp 档不能是精确贴合（Batch12 旧读数 4×32+3×12+12+32+8=216）。
      // 空标题时 Row 用 Spacer 吃掉剩余宽，所以 Spacer 宽就是余量。
      final slack = tester.getSize(find.byType(Spacer)).width;
      expect(
        slack,
        greaterThanOrEqualTo(2.0),
        reason: '侧栏 216 dp 档应留 ≥2 dp 余量，实测 $slack dp',
      );
      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      expect(find.text('跳至当前'), findsOneWidget, reason: '「更多」里应能进入跳至当前');
    });

    testWidgets('侧栏 228 dp（审计边界值）：不溢出', (tester) async {
      await pumpAtScale(
        tester,
        sidebar(228),
        hardwareWidth: 360,
        uiScale: 1.0,
      );
      expect(tester.takeException(), isNull, reason: '侧栏 228 dp 不应溢出');
      expect(find.byTooltip('倒序'), findsOneWidget);
    });

    testWidgets('(300, 1.15) 全屏档：标题仍可见、不溢出', (tester) async {
      await pumpAtScale(
        tester,
        fullscreen(),
        hardwareWidth: 300,
        uiScale: 1.15,
      );
      expect(tester.takeException(), isNull, reason: '300 dp 全屏工具栏不应溢出');
      expect(find.text('选集'), findsOneWidget, reason: '标题应仍在（可 ellipsis）');
      expect(find.byTooltip('关闭'), findsOneWidget, reason: '关闭入口必须常驻');
      final title = tester.widget<Text>(find.text('选集'));
      expect(title.overflow, TextOverflow.ellipsis);
      expect(title.maxLines, 1);
    });

    testWidgets('(360, 1.0) 正对照：7 个入口全直出，无「更多」', (tester) async {
      await pumpAtScale(tester, fullscreen(), hardwareWidth: 360, uiScale: 1.0);
      expect(tester.takeException(), isNull);
      expect(find.byTooltip('更多'), findsNothing, reason: '360 dp 下应全部直出');
      for (final tooltip in [...leading().map((e) => e.tooltip), '倒序', '关闭']) {
        expect(find.byTooltip(tooltip), findsOneWidget, reason: '$tooltip 应直出');
      }
    });
  });

  // ---------------------------------------------------------------------------
  // B12 · 私信首页顶部 4 入口
  // ---------------------------------------------------------------------------
  group('B12 私信顶部入口', () {
    Widget topItems() => WhisperTopItemsWrap(
      children: [
        for (final (name, icon) in [
          ('回复我的', Icons.message_outlined),
          ('@我', Icons.alternate_email_outlined),
          ('收到的赞', Icons.favorite_border_outlined),
          ('系统通知', Icons.notifications_none),
        ])
          WhisperTopItem(
            icon: icon,
            name: name,
            count: 0,
            onTap: () {},
          ),
      ],
    );

    Future<List<Rect>> pumpAndRead(
      WidgetTester tester, {
      required double hardwareWidth,
      required double uiScale,
      required TextScaler textScaler,
    }) async {
      await pumpAtScale(
        tester,
        topItems(),
        hardwareWidth: hardwareWidth,
        uiScale: uiScale,
        textScaler: textScaler,
      );
      return [
        for (final name in ['回复我的', '@我', '收到的赞', '系统通知'])
          tester.getRect(find.text(name)),
      ];
    }

    testWidgets('textScale 2.0 / 360 dp：折成两行且全部留在屏内（不缩字号）', (tester) async {
      final rects = await pumpAndRead(
        tester,
        hardwareWidth: 360,
        uiScale: 1.0,
        textScaler: const TextScaler.linear(2.0),
      );
      expect(
        tester.takeException(),
        isNull,
        reason: 'textScale 2.0 下 4×124 dp > 360 dp，必须折行而不是溢出',
      );
      for (final rect in rects) {
        expect(rect.right, lessThanOrEqualTo(360 + 0.5), reason: '入口越界: $rect');
        expect(rect.left, greaterThanOrEqualTo(-0.5), reason: '入口越界: $rect');
      }
      expect(
        rects.map((rect) => rect.top).toSet().length,
        greaterThanOrEqualTo(2),
        reason: 'textScale 2.0 下应折成两行',
      );
    });

    testWidgets('textScale 2.0 / 300 dp（用户真机）：不溢出', (tester) async {
      final rects = await pumpAndRead(
        tester,
        hardwareWidth: 300,
        uiScale: 1.0,
        textScaler: const TextScaler.linear(2.0),
      );
      expect(
        tester.takeException(),
        isNull,
        reason: '300 dp + textScale 2.0 不应溢出',
      );
      for (final rect in rects) {
        expect(rect.right, lessThanOrEqualTo(300 + 0.5), reason: '入口越界: $rect');
      }
    });

    testWidgets('textScale 1.0：仍是一行（正对照，不改变常规布局）', (tester) async {
      final rects = await pumpAndRead(
        tester,
        hardwareWidth: 360,
        uiScale: 1.0,
        textScaler: TextScaler.noScaling,
      );
      expect(tester.takeException(), isNull);
      expect(
        rects.map((rect) => rect.top).toSet().length,
        1,
        reason: '常规字号下 4 个入口应同行均分',
      );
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
