import 'dart:io';

import 'package:piliplusplus/main.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:piliplusplus/utils/storage_key.dart';
import 'package:piliplusplus/utils/theme_utils.dart';
import 'package:flutter/foundation.dart' show Brightness;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart' show Colors, ThemeMode;

/// 主题来源契约（2026-12-11 删除「视频播放页使用深色主题」开关）。
///
/// 语义（PLAN §2）：**主题深浅色（亮/暗/自动）是唯一来源；纯黑是暗色的全局子
/// 选项**。因此：
/// 1. 视频详情页/评论区/弹窗一律跟随 `Theme.of(context)`，不再有页面级亮暗覆盖；
/// 2. 直播间仍固定深色（媒体页设计）：拿的是主题层的 `ThemeUtils.darkTheme`，
///    纯黑开时随之纯黑 —— 页面不做任何纯黑判断；
/// 3. 纯黑只允许在主题层（`theme_utils`）派生；页面/播放器/直播代码不得读
///    `Pref.isPureBlackTheme`，否则内容语义会被拉进「主题判断」。
///
/// 阴性对照（改回旧实现 → 本文件变红，已实测，见 LANE-DV.md）：
/// - 恢复 `lib/utils/storage_key.dart` 的 `darkVideoPage` 键常量：
///   第 1 组红（lib/ 零引用扫描）；
/// - `lib/pages/video/view.dart` 把 `theme = Theme.of(context)` 改回
///   `plPlayerController.darkVideoPage ? ThemeUtils.darkTheme : Theme.of(context)`：
///   第 1、2 组同时红；
/// - 视频页加回 `Theme(data: ThemeUtils.darkTheme, child: ...)`：第 2 组红；
/// - `lib/pages/live_room/view.dart` 把 `pageTheme` 改成 `Theme.of(context)`：
///   第 3 组红（防止误删直播页深色）；
/// - 任何页面加 `Pref.isPureBlackTheme` 判断：第 4 组红。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;
  late Box<dynamic> setting;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-video-theme-');
    Hive.init(tempDir.path);
    setting = await Hive.openBox<dynamic>('setting');
    GStorage.setting = setting;
    GStorage.video = await Hive.openBox<dynamic>('video');
    GStorage.localCache = await Hive.openBox<dynamic>('localCache');
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  setUp(() async {
    await setting.clear();
  });

  void buildThemes({required bool pureBlack}) {
    setting
      ..put(SettingBoxKey.isPureBlackTheme, pureBlack)
      ..put(SettingBoxKey.dynamicColor, false);
    MyApp.getAllTheme();
  }

  /// 本文件必须拼出被删标识符来做断言，因此扫描 `test/` 时排除自身。
  const selfTestPath = 'test/pages/video_forced_dark_test.dart';

  /// 在 [roots] 下扫描源码，返回提及 [needle] 的文件路径（按字典序）。
  List<String> scan(
    List<String> roots,
    String needle, {
    Set<String> exclude = const {},
  }) {
    final offenders = <String>[];
    for (final root in roots) {
      for (final entity in Directory(root).listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final path = entity.path.replaceAll(r'\', '/');
        if (exclude.contains(path)) continue;
        if (entity.readAsStringSync().contains(needle)) offenders.add(path);
      }
    }
    return offenders..sort();
  }

  const removedSwitch = 'darkVideoPage';

  group('「视频播放页使用深色主题」开关已彻底删除', () {
    test('lib/ 下零引用', () {
      expect(
        scan(['lib'], removedSwitch),
        isEmpty,
        reason: '开关删除后不得再有任何页面/播放器读取 $removedSwitch',
      );
    });

    test('test/ 下零引用（本文件除外）', () {
      expect(
        scan(['test'], removedSwitch, exclude: {selfTestPath}),
        isEmpty,
        reason: '测试也不得再依赖 $removedSwitch',
      );
    });

    test('设置页不再有该开关项', () {
      final settings = File(
        'lib/pages/setting/models/style_settings.dart',
      ).readAsStringSync();
      expect(settings.contains('视频播放页使用深色主题'), isFalse);
      // 纯黑开关的 toast 只判外观，不再看被删开关（PLAN §1）。
      expect(settings.contains('!ThemeUtils.isDarkMode'), isTrue);
      expect(settings.contains('纯黑主题仅在深色外观下生效'), isTrue);
    });
  });

  group('视频页/评论区/弹窗跟随 Theme.of(context)', () {
    /// 视频域曾经包 `Theme(data: ThemeUtils.darkTheme)` 的 4 个文件。
    const videoThemeFiles = <String>[
      'lib/pages/video/view.dart',
      'lib/pages/video/controller.dart',
      'lib/pages/video/reply_new/view.dart',
      'lib/pages/video/widgets/header_mixin.dart',
    ];

    for (final path in videoThemeFiles) {
      test('$path 不自行取 darkTheme', () {
        expect(
          File(path).readAsStringSync().contains('ThemeUtils.darkTheme'),
          isFalse,
          reason: '$path 不得再做页面级亮暗覆盖（应跟随 Theme.of(context)）',
        );
      });
    }

    test('视频页主题快照取自 Theme.of(context)', () {
      final view = File('lib/pages/video/view.dart').readAsStringSync();
      expect(
        RegExp(r'theme\s*=\s*Theme\.of\(context\);').hasMatch(view),
        isTrue,
        reason: '视频页不得自行决定亮/暗（应跟随上下文主题）',
      );
    });

    test('回复页不再覆写 initTheme（沿用基类的 Theme.of(context)）', () {
      final reply = File(
        'lib/pages/video/reply_new/view.dart',
      ).readAsStringSync();
      expect(reply.contains('void initTheme('), isFalse);
      expect(reply.contains('Theme(data: theme, child: child)'), isFalse);
    });

    test('全库不存在 plainDarkTheme / forcedDarkTheme 特例', () {
      expect(scan(['lib'], 'plainDarkTheme'), isEmpty);
      expect(scan(['lib'], 'forcedDarkTheme'), isEmpty);
    });
  });

  group('直播间保留自有固定深色（媒体页设计，非页面级纯黑判断）', () {
    // 逐字字符串对 `dart format` 折行敏感（REVIEW-DV F3），统一用宽松正则。
    final pageThemeRe = RegExp(r'get\s+pageTheme\s*=>\s*ThemeUtils\.darkTheme');
    final darkThemeRe = RegExp(r'ThemeUtils\.darkTheme');

    test('live_room/view.dart 的 pageTheme 仍是 darkTheme', () {
      final live = File('lib/pages/live_room/view.dart').readAsStringSync();
      expect(
        pageThemeRe.hasMatch(live),
        isTrue,
        reason: '直播媒体页默认深色是独立语义，删开关时不得误删',
      );
      expect(
        RegExp(r'data:\s*pageTheme').hasMatch(live),
        isTrue,
      );
    });

    test('bottom_control 的弹层主题仍是 darkTheme', () {
      final bottom = File(
        'lib/pages/live_room/widgets/bottom_control.dart',
      ).readAsStringSync();
      expect(darkThemeRe.hasMatch(bottom), isTrue);
    });

    test('粉丝勋章弹窗与直播态定时关闭弹窗仍强制深色（REVIEW-DV F1）', () {
      for (final path in const [
        'lib/pages/live_room/medal/medal_mixin.dart',
        'lib/services/shutdown_timer_service.dart',
      ]) {
        expect(
          darkThemeRe.hasMatch(File(path).readAsStringSync()),
          isTrue,
          reason: '$path 的媒体页深色不得被误删',
        );
      }
    });
  });

  group('纯黑只在主题层决定', () {
    /// 主题层：派生 + 入口 + 设置 UI。存储层（storage_key/storage_pref）只是
    /// 存取访问器，不构成「页面决定纯黑」。`lib/main.dart` 不直接引用该键
    /// （REVIEW-DV F2），故意不列入允许清单，让它一旦出现就被拦下。
    bool isThemeLayer(String path) =>
        path == 'lib/utils/theme_utils.dart' ||
        path == 'lib/utils/storage_key.dart' ||
        path == 'lib/utils/storage_pref.dart' ||
        path.startsWith('lib/pages/setting/');

    test('lib/ 下除主题层外不读 isPureBlackTheme', () {
      final offenders = scan(
        ['lib'],
        'isPureBlackTheme',
      ).where((p) => !isThemeLayer(p)).toList();
      expect(
        offenders,
        isEmpty,
        reason: '页面/播放器/直播不得自行判断纯黑：纯黑属于主题层（$offenders）',
      );
    });
  });

  test('纯黑开时直播间拿到的 darkTheme 就是纯黑（语义预期）', () {
    buildThemes(pureBlack: true);
    ThemeUtils.themeMode = ThemeMode.dark;
    expect(ThemeUtils.darkTheme.colorScheme.surface, Colors.black);
    expect(ThemeUtils.darkTheme.brightness, Brightness.dark);

    buildThemes(pureBlack: false);
    expect(ThemeUtils.darkTheme.colorScheme.surface, isNot(Colors.black));
  });
}
