import 'dart:io';

import 'package:piliplusplus/common/widgets/svg/level_icon.dart' show UserLevel;
import 'package:piliplusplus/grpc/bilibili/app/im/v1.pb.dart'
    show Setting, SettingRedirect;
import 'package:piliplusplus/main.dart' show MyApp;
import 'package:piliplusplus/models/model_avatar.dart' show BaseOfficialVerify;
import 'package:piliplusplus/models/search/result.dart' show SearchUserItemModel;
import 'package:piliplusplus/models_new/download/bili_download_entry_info.dart';
import 'package:piliplusplus/models_new/live/live_fans_medal/anchor_info.dart';
import 'package:piliplusplus/models_new/live/live_fans_medal/item.dart';
import 'package:piliplusplus/models_new/live/live_fans_medal/medal.dart';
import 'package:piliplusplus/models_new/live/live_medal_wall/uinfo_medal.dart';
import 'package:piliplusplus/pages/common/multi_select/base.dart';
import 'package:piliplusplus/pages/download/detail/widgets/item.dart';
import 'package:piliplusplus/pages/fans_medal/view.dart' show FansMedalDeleteSummary;
import 'package:piliplusplus/pages/live_room/medal/medal_mixin.dart'
    show MedalListTile;
import 'package:piliplusplus/pages/member/widget/medal_widget.dart';
import 'package:piliplusplus/pages/search_panel/user/widgets/item.dart';
import 'package:piliplusplus/pages/whisper_settings/widgets/item.dart';
import 'package:piliplusplus/services/download/download_service.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

/// Batch10 UI-3（P2 排版）：账号/私信/搜索/下载详情侧四处「文案长度是常态」
/// 的横向溢出。
///
/// 真机口径（用户裁定后的正确来源）：262 dp 不是设备显示尺寸，而是 App 自己的
/// 「界面缩放」。硬件逻辑宽 300 dp、`设置 → 界面缩放` = 1.15 ⇒ 有效宽
/// 300 / 1.15 ≈ 260.9 dp。实现是 `lib/common/widgets/scale_app.dart` 的
/// `ScaledWidgetsFlutterBinding`（dpr × scaleFactor ⇒ 布局宽 = 硬件宽 / uiScale）
/// 加上 `MyApp.scaledMediaQuery`（`main.dart` 的 `_builder`，MediaQuery.size
/// 同样除以 uiScale）。所以测试按 (硬件宽, uiScale) 矩阵推进，而不是硬写某个
/// 像素宽：布局宽 = 硬件宽 / uiScale，MediaQuery.size 由生产同一个
/// `MyApp.scaledMediaQuery` 给出。
///
/// 每条断言两件事：① 该档下不得有 RenderFlex overflow / 布局异常；② 被修的
/// 字段在**最窄档**仍能读出可辨识内容（不变量是「没有整体消失」，宽度阈值按
/// Ahem 测试字体的等宽字形换算，见各条注释）。
///
/// 阴性对照：
/// - `nc/b10-ui3-1`：去掉 B05 的 `Expanded` ⇒ 外层 Row 里 Column 拿无界宽，
///   20 字用户名（280 dp）把等级牌顶出屏外，`B05` 用例在 (300, 1.15) 变红。
/// - `nc/b10-ui3-2`：去掉 B06 的 `ConstrainedBox(maxWidth: 140)` ⇒ trailing 吃
///   掉整个 tile 宽（ListTile 断言 / 标题宽度塌成 0），`B06` 用例变红。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-ui3-fit-');
    Hive.init(tempDir.path);
    // PendantAvatar / NetworkImgLayer 的静态字段会读 Pref（Hive setting box）。
    GStorage.setting = await Hive.openBox<dynamic>('setting');
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  const groups = [
    _Group(300, 1.0),
    _Group(300, 1.15),
    _Group(360, 1.0),
    _Group(360, 1.3),
    _Group(411, 1.0),
  ];

  /// 把测试表面钉成「硬件宽 × 界面缩放」：dpr 乘 uiScale ⇒ 布局宽 = 硬件宽 / uiScale
  /// （与 `ScaledWidgetsFlutterBinding` 一致）。MediaQuery 再用生产同一个
  /// `MyApp.scaledMediaQuery` 覆盖，保证 `MediaQuery.size` 也是有效宽。
  Future<void> pumpScaled(
    WidgetTester tester,
    _Group g,
    Widget child,
  ) async {
    const dpr = 4.8;
    tester.view.physicalSize = Size(g.hardwareWidth * dpr, 800 * dpr);
    tester.view.devicePixelRatio = dpr * g.uiScale;
    addTearDown(tester.view.reset);
    final mq = MyApp.scaledMediaQuery(
      MediaQueryData(size: Size(g.hardwareWidth, 800)),
      g.uiScale,
    );
    expect(
      mq.size.width,
      closeTo(g.width, 0.01),
      reason: '有效宽口径：硬件宽 / uiScale',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(data: mq, child: child),
      ),
    );
    await tester.pump();
  }

  RenderParagraph paragraphOf(WidgetTester tester, String text) =>
      tester.renderObject<RenderParagraph>(find.text(text));

  FansMedalItem medalItem({
    required String medalName,
    required String nickName,
  }) => FansMedalItem(
    medal: Medal(
      intimacy: 0,
      nextIntimacy: 0,
      todayFeed: 0,
      dayLimit: 0,
      wearingStatus: 0,
    ),
    anchorInfo: AnchorInfo(nickName: nickName),
    uinfoMedal: UinfoMedal(
      name: medalName,
      level: 24,
      id: 1,
      ruid: 2,
      v2MedalColorStart: '#4C7DFF99',
      v2MedalColorText: '#FFFFFFFF',
    ),
  );

  // 服务端常态文案：勋章名 8 全角字、主播昵称 8 全角字（B 站昵称上限 20）。
  const medalName = '哔哩哔哩粉丝牌';
  const anchorNick = '哔哩哔哩番剧官方';

  group('B03 我的粉丝勋章列表行（medal_mixin.dart）', () {
    for (final g in groups) {
      testWidgets('${g.label}：勋章行不溢出，昵称仍可辨识', (tester) async {
        final item = medalItem(medalName: medalName, nickName: anchorNick);
        await pumpScaled(
          tester,
          g,
          Scaffold(
            body: AlertDialog(
              // 与 showMedalDialog 的约束一致：minWidth/maxWidth 380 会被屏宽夹小。
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
              constraints: const BoxConstraints(
                minWidth: 380,
                maxWidth: 380,
                maxHeight: 420,
              ),
              title: const Text('我的粉丝勋章'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [MedalListTile(item: item, onTap: () {})],
              ),
            ),
          ),
        );

        expect(
          tester.takeException(),
          isNull,
          reason: '${g.label}：勋章行不应溢出',
        );
        final nick = paragraphOf(tester, anchorNick);
        final nickText = tester.widget<Text>(find.text(anchorNick));
        expect(nickText.maxLines, 1);
        expect(nickText.overflow, TextOverflow.ellipsis);
        // 4 字 + 省略号 = 5 个 Ahem 等宽字形（14sp ⇒ 70 dp）。
        // 最窄档 title 宽 ~93 dp，Wrap 把昵称换到第二行后仍拿到整行宽。
        expect(
          nick.size.width,
          greaterThanOrEqualTo(70),
          reason: '${g.label}：昵称可见宽度 ${nick.size.width} 太窄，等于消失',
        );
        // 勋章牌没有被顶出对话框。
        final dialog = tester.getRect(find.byType(AlertDialog));
        final medal = tester.getRect(find.byType(MedalWidget));
        expect(medal.right, lessThanOrEqualTo(dialog.right + 0.01));
      });
    }
  });

  group('B04 删除粉丝勋章确认框摘要行（fans_medal/view.dart）', () {
    for (final g in groups) {
      testWidgets('${g.label}：摘要行不溢出，昵称仍可辨识', (tester) async {
        final item = medalItem(medalName: medalName, nickName: anchorNick);
        final colorScheme = ColorScheme.fromSeed(
          seedColor: const Color(0xFFFB7299),
        );
        await pumpScaled(
          tester,
          g,
          Scaffold(
            body: AlertDialog(
              title: const Text('删除粉丝勋章须知'),
              content: Column(
                spacing: 10,
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FansMedalDeleteSummary(
                    item: item,
                    medalWidget: MedalWidget.fromMedalInfo(
                      medal: item.uinfoMedal,
                      padding: MedalWidget.mediumPadding,
                    ),
                    descStyle: TextStyle(
                      fontSize: 13,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );

        expect(
          tester.takeException(),
          isNull,
          reason: '${g.label}：确认框摘要行不应溢出',
        );
        final nick = paragraphOf(tester, anchorNick);
        final nickText = tester.widget<Text>(find.text(anchorNick));
        expect(nickText.maxLines, 1);
        expect(nickText.overflow, TextOverflow.ellipsis);
        // 摘要行在有效宽 261 dp 时内容宽 ~133 dp；Wrap 让昵称独占一行，
        // 8 字（112 dp）整段可见。阈值仍按「4 字 + 省略号」= 5 字形 = 70 dp。
        expect(
          nick.size.width,
          greaterThanOrEqualTo(70),
          reason: '${g.label}：昵称可见宽度 ${nick.size.width} 太窄，等于消失',
        );
        final dialog = tester.getRect(find.byType(AlertDialog));
        expect(
          tester.getRect(find.text('主播:  ')).right,
          lessThanOrEqualTo(dialog.right + 0.01),
        );
      });
    }
  });

  group('B05 搜索用户项（search_panel/user/widgets/item.dart）', () {
    // 20 全角字 = B 站昵称上限；官方认证 desc 取同一量级的长文案。
    const uname = '这是一个二十个字的超长用户名示例';
    const verifyDesc = 'bilibili 知名UP主，游戏区年度百大UP主，官方认证账号';

    for (final g in groups) {
      testWidgets('${g.label}：用户名/认证文案不把等级牌顶出屏', (tester) async {
        final item = SearchUserItemModel(
          mid: 1,
          uname: uname,
          fans: 123456,
          videos: 789,
          upic: '',
          level: 6,
          isSeniorMember: 0,
          officialVerify: BaseOfficialVerify.fromJson({
            'type': 1,
            'desc': verifyDesc,
          }),
        );
        await pumpScaled(
          tester,
          g,
          Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SearchUserItem(item: item),
            ),
          ),
        );

        expect(
          tester.takeException(),
          isNull,
          reason: '${g.label}：搜索用户项不应溢出',
        );
        final unameP = paragraphOf(tester, uname);
        final unameText = tester.widget<Text>(find.text(uname));
        expect(unameText.maxLines, 1);
        expect(unameText.overflow, TextOverflow.ellipsis);
        // 4 字 + 省略号 = 5 个 14sp 字形 = 70 dp；最窄档 Column 宽 ~194 dp，
        // 减去等级牌 25 + 间距 6 仍有 ~163 dp。
        expect(
          unameP.size.width,
          greaterThanOrEqualTo(70),
          reason: '${g.label}：用户名可见宽度 ${unameP.size.width} 太窄',
        );
        // 等级牌必须留在屏内（去掉外层 Expanded 时被顶出 → 本断言红）。
        final level = tester.getRect(find.byType(UserLevel));
        expect(
          level.right,
          lessThanOrEqualTo(g.width + 0.01),
          reason: '${g.label}：等级牌被顶出有效宽 ${g.width}',
        );
        final desc = paragraphOf(tester, verifyDesc);
        final descText = tester.widget<Text>(find.text(verifyDesc));
        expect(descText.maxLines, 1);
        expect(descText.overflow, TextOverflow.ellipsis);
        expect(
          desc.size.width,
          greaterThanOrEqualTo(70),
          reason: '${g.label}：认证文案可见宽度 ${desc.size.width} 太窄',
        );
      });
    }
  });

  group('B06 私信设置项 trailing（whisper_settings/widgets/item.dart）', () {
    // proto 文案长度由服务端决定，没有客户端上限。
    const title = '消息通知与免打扰设置';
    const summary = '已开启 · 仅接收关注人消息与特别关注提醒，免打扰时段 23:00-07:00';

    for (final g in groups) {
      testWidgets('${g.label}：trailing 不挤塌标题', (tester) async {
        final setting = Setting()
          ..redirect = (SettingRedirect()
            ..title = title
            ..selectedSummary = summary);
        await pumpScaled(
          tester,
          g,
          Scaffold(
            body: ImSettingsItem(
              item: setting,
              onSet: () async => true,
              onRedirect: () {},
            ),
          ),
        );

        expect(
          tester.takeException(),
          isNull,
          reason: '${g.label}：设置项不应溢出',
        );
        final trailing = paragraphOf(tester, summary);
        // ConstrainedBox(maxWidth: 140) ⇒ trailing 文案不超过 140 dp
        // （去掉约束时它吃掉整个 tile 宽，标题塌成 0 → 本断言红）。
        expect(
          trailing.size.width,
          lessThanOrEqualTo(140.0),
          reason: '${g.label}：trailing 文案宽 ${trailing.size.width} 超过 140',
        );
        expect(trailing.size.width, greaterThan(0));
        // 标题不能被挤成 0 宽：CI 实测最窄档 title 宽 64.9 dp（有效宽 260.9 −
        // tile 内边距 − trailing 140 − 标题间距），10 字标题折行后完整可读。
        // 阈值按 Ahem 等宽字形取 4 字 = 56 dp（去掉 ConstrainedBox 时标题宽成 0）。
        final titleP = paragraphOf(tester, title);
        expect(
          titleP.size.width,
          greaterThanOrEqualTo(56),
          reason: '${g.label}：标题宽 ${titleP.size.width} 被 trailing 挤塌',
        );
        expect(
          titleP.size.height,
          greaterThan(14),
          reason: '${g.label}：标题应分两行完整可读',
        );
      });
    }
  });

  group('B07 下载详情项进度行（download/detail/widgets/item.dart）', () {
    // 最长状态文案 + 15 半角数字同屏（审计 B07 的算式用例）。
    const statusMsg = '获取播放地址失败';
    const progressStr = '123.4MB/567.8MB';

    for (final g in groups) {
      testWidgets('${g.label}：状态与已下/总量都可见且不溢出', (tester) async {
        final entry = BiliDownloadEntryInfo(
          isCompleted: false,
          totalBytes: 567800000,
          downloadedBytes: 123400000,
          title: 'title',
          cover: '',
          preferedVideoQuality: 80,
          guessedTotalBytes: 567800000,
          totalTimeMilli: 1000,
          danmakuCount: 0,
          avid: 1,
          bvid: 'BV1',
        );
        final item = DetailItem(
          entry: entry,
          downloadService: DownloadService(),
          showTitle: true,
          controller: _FakeMultiSelect(),
        );
        // 详情页是 SliverGrid：行宽 = 有效宽 − 左右 safeSpace 12×2 − 封面
        // （行高 ~70 dp × 16/10 ≈ 112 dp）− 间距 10。
        final rowWidth = g.width - 24 - 112 - 10;
        final colorScheme = ColorScheme.fromSeed(
          seedColor: const Color(0xFFFB7299),
        );
        await pumpScaled(
          tester,
          g,
          Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: rowWidth,
                child: item.progressWidget(
                  statusMsg: statusMsg,
                  progressStr: progressStr,
                  progress: 0.2,
                  color: colorScheme.outline,
                  highlightColor: colorScheme.secondaryContainer,
                ),
              ),
            ),
          ),
        );

        expect(
          tester.takeException(),
          isNull,
          reason: '${g.label}：进度行不应溢出（Stack 会静默裁掉右侧数字）',
        );
        final statusP = paragraphOf(tester, statusMsg);
        final progressP = paragraphOf(tester, progressStr);
        // 两个 Text 都成了 Flexible：各拿 ~行宽/2，最窄档仍有 48 dp
        // （3 字 + 省略号）可见，而不是被 Stack 静默裁掉。
        expect(
          statusP.size.width,
          greaterThanOrEqualTo(48),
          reason: '${g.label}：状态宽 ${statusP.size.width} 太窄',
        );
        expect(
          progressP.size.width,
          greaterThanOrEqualTo(48),
          reason: '${g.label}：已下/总量宽 ${progressP.size.width} 太窄',
        );
        expect(
          statusP.size.width + progressP.size.width,
          lessThanOrEqualTo(rowWidth + 0.01),
          reason: '${g.label}：两段文案合计超出可用宽 $rowWidth',
        );
      });
    }
  });
}

class _Group {
  const _Group(this.hardwareWidth, this.uiScale);

  final double hardwareWidth;
  final double uiScale;

  /// 有效宽 = 硬件逻辑宽 / 界面缩放（生产里由 ScaledWidgetsFlutterBinding 的
  /// dpr × scaleFactor 与 MyApp.scaledMediaQuery 共同保证）。
  double get width => hardwareWidth / uiScale;

  String get label =>
      '硬件 ${hardwareWidth.toInt()} dp / 界面缩放 $uiScale（有效宽 ${width.toStringAsFixed(1)} dp）';
}

/// `DetailItem.progressWidget` 只需要实例，不读 controller；这里给一个空实现。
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
