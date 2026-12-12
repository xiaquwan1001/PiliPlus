import 'dart:io';

import 'package:piliplusplus/utils/grid.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:piliplusplus/utils/storage_key.dart';
import 'package:piliplusplus/utils/storage_pref.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fake_box.dart';

/// Batch11 M2 + Batch15 —— `recommendCardWidth` 并入 `smallCardWidth`。
///
/// 读路径：`Pref.smallCardWidth` 只认新 key，缺省 240；旧 key 由
/// `Pref.migrateLegacyCardWidth()` 在启动时**一次性搬值并删键**（Batch15 起
/// 不再做只读回退 —— 回退会让两档语义漂移长期留在代码里）。
/// `rcmd/view.dart` 与 `Grid.smallCardWidth` 必须同一读取来源。
///
/// 阴性对照（本 lane 另跑）：
/// - nc/b11-m2-1：删掉旧 key 回退 → 「只存旧 key ⇒ 读 200」变红（读到默认 240）；
/// - nc/b15-cardwidth：迁移只删旧键不搬值（或搬值时覆盖已有新值）→ 前两条变红。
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

  group('Pref.smallCardWidth 读路径', () {
    test('只存新 key ⇒ 读新 key', () {
      setting.data[SettingBoxKey.smallCardWidth] = 200.0;
      expect(Pref.smallCardWidth, 200.0);
    });

    test('都不存 ⇒ 默认 240', () {
      expect(Pref.smallCardWidth, 240.0);
    });

    test('旧 key 不再参与读取（迁移前读到默认值）', () {
      setting.data[SettingBoxKey.recommendCardWidth] = 200.0;
      expect(
        Pref.smallCardWidth,
        240.0,
        reason: '读路径只认 smallCardWidth；旧 key 由启动迁移搬走',
      );
    });
  });

  group('migrateLegacyCardWidth 一次性迁移', () {
    test('只存旧 key 200 ⇒ 搬到新 key，旧键被删', () {
      setting.data[SettingBoxKey.recommendCardWidth] = 200.0;
      Pref.migrateLegacyCardWidth();
      expect(setting.data[SettingBoxKey.smallCardWidth], 200.0);
      expect(setting.data.containsKey(SettingBoxKey.recommendCardWidth), isFalse);
      expect(Pref.smallCardWidth, 200.0);
    });

    test('新 key 已有值 ⇒ 不覆盖新值，只删旧键', () {
      setting.data
        ..[SettingBoxKey.recommendCardWidth] = 300.0
        ..[SettingBoxKey.smallCardWidth] = 180.0;
      Pref.migrateLegacyCardWidth();
      expect(setting.data[SettingBoxKey.smallCardWidth], 180.0);
      expect(setting.data.containsKey(SettingBoxKey.recommendCardWidth), isFalse);
    });

    test('都没有 ⇒ 不写任何键（保留默认 240）', () {
      Pref.migrateLegacyCardWidth();
      expect(setting.data, isEmpty);
      expect(Pref.smallCardWidth, 240.0);
    });

    test('幂等：连调两次无副作用', () {
      setting.data[SettingBoxKey.recommendCardWidth] = 200.0;
      Pref.migrateLegacyCardWidth();
      Pref.migrateLegacyCardWidth();
      expect(setting.data[SettingBoxKey.smallCardWidth], 200.0);
      expect(setting.data.length, 1);
    });
  });

  group('Grid 与 rcmd/view 同一读取来源（源码断言）', () {
    test('Grid.smallCardWidth 惰性跟随箱内值', () {
      setting.data[SettingBoxKey.smallCardWidth] = 260.0;
      expect(Grid.smallCardWidth, 260.0);
    });

    test('rcmd/view.dart 读 Grid.smallCardWidth，不再读旧 key', () {
      final src = File('lib/pages/rcmd/view.dart').readAsStringSync();
      expect(
        src.contains('Grid.smallCardWidth'),
        isTrue,
        reason: '主页推荐流必须与其他列表页同一来源 Grid.smallCardWidth',
      );
      expect(
        src.contains('recommendCardWidth'),
        isFalse,
        reason: '旧 key 只由 Pref.migrateLegacyCardWidth 处理，页面读取点不得引用',
      );
    });

    test('设置页只写新 key，不再写 recommendCardWidth', () {
      final src = File('lib/pages/setting/models/style_settings.dart')
          .readAsStringSync();
      expect(
        src.contains('put(SettingBoxKey.recommendCardWidth'),
        isFalse,
        reason: '写路径只写 smallCardWidth（旧 key 只由启动迁移删除）',
      );
      expect(
        src.contains('DualSliderDialog'),
        isFalse,
        reason: '两档滑块已合并为单项单滑块',
      );
    });
  });
}
