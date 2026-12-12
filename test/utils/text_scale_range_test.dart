import 'dart:io';

import 'package:piliplusplus/common/style/app_metrics.dart';
import 'package:piliplusplus/main.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// Batch14 L-p2：字号缩放区间「单一来源」+ `spaceXs` 常量化的门禁。
///
/// 口径（理由见 REPORT-L-p2.md）：唯一来源 = `MyApp.minTextScale` /
/// `MyApp.maxTextScale`，即读出口 `clampTextScale` 用的同一组常量；设置页滑块
/// `min`/`max`、初值、保存全部引用它。选择「放宽滑块到 [0.8, 2.0]」而不是收紧
/// 读出口，是因为收紧会让存量 1.7–2.0 用户的全站字号变小（未裁定的产品变更），
/// 而放宽只让存量值能在滑块上被表达（旧实现会把 >1.6 的值喂给 `Slider`，
/// 触发 `value` 必须在 `[min, max]` 内的断言）。
///
/// 阴性对照（nc/b14-p2）：
/// - 滑块改回 `min: 0.85 / max: 1.6` ⇒ 「滑块 min/max 同源」组红；
/// - `_selectedScale` 初值/保存去掉 `clampTextScale` ⇒ 「初值与保存」组红；
/// - `spaceXs` 改回 `? 4 : 4` ⇒ 「spaceXs 不再走判据」组红。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    // `AppMetrics.isCompactLayout` → `Pref.compactMode` → GStorage 静态箱。
    GStorage.setting = FakeBox<dynamic>('setting');
    GStorage.video = FakeBox<dynamic>('video');
    GStorage.localCache = FakeBox<dynamic>('localCache');
  });

  group('clampTextScale 边界', () {
    test('区间端点与界内值原样通过', () {
      expect(MyApp.clampTextScale(0.8), MyApp.minTextScale);
      expect(MyApp.clampTextScale(2.0), MyApp.maxTextScale);
      expect(MyApp.clampTextScale(1.0), 1.0);
    });

    test('越界值夹到端点（0.1 ⇒ 下限；3.0 ⇒ 上限）', () {
      expect(MyApp.clampTextScale(0.1), MyApp.minTextScale);
      expect(MyApp.clampTextScale(0.1), 0.8);
      expect(MyApp.clampTextScale(3.0), MyApp.maxTextScale);
      expect(MyApp.clampTextScale(3.0), 2.0);
    });

    test('NaN/非有限值回落默认 1.0，而不是夹到下限', () {
      expect(MyApp.clampTextScale(double.nan), 1.0);
      expect(MyApp.clampTextScale(double.infinity), 1.0);
    });
  });

  group('设置页滑块与读出口同源（源码相对位置断言）', () {
    late final String mainSource = File('lib/main.dart').readAsStringSync();
    late final String fontSetting = File(
      'lib/pages/setting/pages/font_setting.dart',
    ).readAsStringSync();

    test('读出口 clamp 用的就是 minTextScale/maxTextScale', () {
      final fnAt = mainSource.indexOf('static double clampTextScale(');
      expect(fnAt, greaterThan(0), reason: 'clampTextScale 定义消失');
      final retAt = mainSource.indexOf('return value.clamp(', fnAt);
      expect(retAt, greaterThan(fnAt), reason: 'clamp 调用消失');
      expect(
        mainSource.substring(retAt, retAt + 60),
        contains('clamp(minTextScale, maxTextScale)'),
        reason: '读出口必须夹在同一组常量上，不能另起字面量',
      );
    });

    test('滑块 min/max 引用同一组常量，且夹在 value 与 divisions 之间', () {
      // 页面里有两个 Slider：字重（0–8）在前、字号在后，故先用「字号：」定位。
      final labelAt = fontSetting.indexOf("'字号：'");
      expect(labelAt, greaterThan(0), reason: '字号行消失');
      final sliderAt = fontSetting.indexOf('child: Slider(', labelAt);
      expect(sliderAt, greaterThan(labelAt), reason: '字号 Slider 消失');
      final divisionsAt = fontSetting.indexOf('divisions:', sliderAt);
      expect(divisionsAt, greaterThan(sliderAt), reason: 'divisions 参数消失');
      final block = fontSetting.substring(sliderAt, divisionsAt);

      final valueAt = block.indexOf('value: _selectedScale');
      final minAt = block.indexOf('min: MyApp.minTextScale');
      final maxAt = block.indexOf('max: MyApp.maxTextScale');
      expect(valueAt, greaterThan(-1), reason: '滑块 value 不再绑 _selectedScale');
      expect(
        minAt,
        greaterThan(valueAt),
        reason: '滑块 min 未引用 MyApp.minTextScale',
      );
      expect(
        maxAt,
        greaterThan(minAt),
        reason: '滑块 max 未引用 MyApp.maxTextScale',
      );
      expect(
        RegExp(r'min:\s*\d').hasMatch(block),
        isFalse,
        reason: '滑块 min 不得再写死字面量（双源正是本次要清的问题）',
      );
      expect(
        RegExp(r'max:\s*\d').hasMatch(block),
        isFalse,
        reason: '滑块 max 不得再写死字面量',
      );
    });

    test('初值与保存都经 clampTextScale（导入越界值不会喂给 Slider）', () {
      final initAt = fontSetting.indexOf('double _selectedScale =');
      expect(initAt, greaterThan(0), reason: '_selectedScale 初值消失');
      final initLine = fontSetting.substring(
        initAt,
        fontSetting.indexOf(';', initAt),
      );
      expect(
        initLine,
        contains('MyApp.clampTextScale(Pref.defaultTextScale)'),
        reason: '初值必须 clamp，否则存量 1.8 会让 Slider 断言失败',
      );

      final saveAt = fontSetting.indexOf('SettingBoxKey.defaultTextScale:');
      expect(saveAt, greaterThan(0), reason: '保存路径消失');
      final saveLine = fontSetting.substring(
        saveAt,
        fontSetting.indexOf(',', saveAt),
      );
      expect(
        saveLine,
        contains('MyApp.clampTextScale(_selectedScale)'),
        reason: '保存前必须 clamp，落盘值与读出口同口径',
      );
    });
  });

  group('spaceXs 两档同为 4', () {
    testWidgets('紧凑档（300 dp）与常规档（360 dp）都返回 4', (tester) async {
      Future<double> readSpaceXs(double width) async {
        late double result;
        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(size: Size(width, 700)),
            child: Builder(
              builder: (context) {
                result = AppMetrics.spaceXs(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        return result;
      }

      expect(await readSpaceXs(300), 4.0, reason: '紧凑档');
      expect(await readSpaceXs(360), 4.0, reason: '常规档');
    });

    test('源码里 spaceXs 不再走紧凑档判据', () {
      final source = File('lib/common/style/app_metrics.dart')
          .readAsStringSync();
      final at = source.indexOf('static double spaceXs(');
      expect(at, greaterThan(0), reason: 'spaceXs 定义消失');
      final end = source.indexOf('static double spaceS(', at);
      expect(end, greaterThan(at), reason: 'spaceS 定义消失（用作区间右界）');
      final body = source.substring(at, end);
      expect(body, contains('=> 4'), reason: '应收敛为常量返回');
      expect(body.contains('?'), isFalse, reason: '退化三元 `? 4 : 4` 必须清掉');
      expect(body.contains('isCompactLayout'), isFalse, reason: '两档同值，不应再读判据');
    });
  });
}

/// 只实现读路径用到的 `Box` API；其余成员直接炸。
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
