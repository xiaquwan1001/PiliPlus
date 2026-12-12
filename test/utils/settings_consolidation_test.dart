import 'dart:io';

import 'package:piliplusplus/utils/grid.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:piliplusplus/utils/storage_key.dart';
import 'package:piliplusplus/utils/storage_pref.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// Batch11 M2 —— `recommendCardWidth` 并入 `smallCardWidth`（合并 1 项）。
///
/// 读路径：`Pref.smallCardWidth` = 新 key 优先 → 旧 key `recommendCardWidth`
/// **只读回退**（不回写，保老用户不回默认）→ 默认 240。写路径只写新 key。
/// `rcmd/view.dart` 与 `Grid.smallCardWidth` 必须同一读取来源。
///
/// 阴性对照（本 lane 另跑）：
/// - nc/b11-m2-1：删掉旧 key 回退 → 「只存旧 key ⇒ 读 200」变红（读到默认 240）。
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

  group('Pref.smallCardWidth 四态', () {
    test('只存旧 key 240，再存新 key 200 ⇒ 新 key 优先读 200', () {
      setting.data[SettingBoxKey.recommendCardWidth] = 240.0;
      setting.data[SettingBoxKey.smallCardWidth] = 200.0;
      expect(Pref.smallCardWidth, 200.0);
    });

    test('只存旧 key 200（新 key 无值）⇒ 回退读 200，不回默认', () {
      setting.data[SettingBoxKey.recommendCardWidth] = 200.0;
      expect(Pref.smallCardWidth, 200.0, reason: '旧 key 只读回退必须生效');
    });

    test('两个都存 ⇒ 新 key 优先', () {
      setting.data
        ..[SettingBoxKey.recommendCardWidth] = 300.0
        ..[SettingBoxKey.smallCardWidth] = 180.0;
      expect(Pref.smallCardWidth, 180.0);
    });

    test('都不存 ⇒ 默认 240', () {
      expect(Pref.smallCardWidth, 240.0);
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
        reason: '旧 key 只保留 Pref 层回退，页面读取点不得引用',
      );
    });

    test('设置页只写新 key，不再写 recommendCardWidth', () {
      final src = File('lib/pages/setting/models/style_settings.dart')
          .readAsStringSync();
      expect(
        src.contains('put(SettingBoxKey.recommendCardWidth'),
        isFalse,
        reason: '写路径只写 smallCardWidth（旧 key 只读不写）',
      );
      expect(
        src.contains('DualSliderDialog'),
        isFalse,
        reason: '两档滑块已合并为单项单滑块',
      );
    });
  });
}

/// 只实现读路径用到的 `Box` API；其余成员直接炸，避免测试悄悄依赖未实现语义。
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
