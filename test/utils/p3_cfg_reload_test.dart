import 'dart:convert';
import 'dart:typed_data';

import 'package:piliplusplus/common/constants.dart';
import 'package:piliplusplus/utils/config_archive.dart';
import 'package:piliplusplus/utils/global_data.dart';
import 'package:piliplusplus/utils/grid.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:piliplusplus/utils/storage_key.dart';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fake_box.dart';

/// Batch10 P3-cfg lane：B3-08（GlobalData 快照刷新）+ F3-13（Grid.smallCardWidth
/// 惰性读 Pref）。B3-15 的测试见 p3_archive_format_test.dart。
///
/// 阴性对照（注入破坏 → CI 变红）：
/// - nc/b10-p3c-1：删掉 `import()` 里 `GlobalData().reloadFromPref()` 调用
///   → 「导入后快照字段跟随箱内值」变红。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeBox<dynamic> setting;
  late FakeBox<dynamic> video;
  late FakeBox<dynamic> localCache;

  setUpAll(() {
    setting = FakeBox<dynamic>('setting');
    video = FakeBox<dynamic>('video');
    localCache = FakeBox<dynamic>('localCache');
    // Pref 的静态箱在首次访问时从 GStorage 取值，必须先注入。
    GStorage.setting = setting;
    GStorage.video = video;
    GStorage.localCache = localCache;
  });

  setUp(() {
    setting.data.clear();
    video.data.clear();
    localCache.data.clear();
  });

  Uint8List buildZip(Map<String, String> entries) {
    final archive = Archive();
    entries.forEach((name, content) {
      archive.add(ArchiveFile.string(name, content));
    });
    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  Map<String, String> buildArchiveEntries({
    Object? formatVersion = 1,
    Map<String, Object>? settingBox,
  }) {
    final meta = <String, Object?>{
      'type': 'data_archive',
      'formatVersion': formatVersion,
      'appName': Constants.appName,
    };
    return {
      ConfigArchive.metaFileName: jsonEncode(meta),
      if (settingBox != null)
        ConfigArchive.settingFileName: jsonEncode({
          'setting': settingBox,
          'video': <String, Object?>{},
        }),
    };
  }

  group('B3-08 GlobalData.reloadFromPref', () {
    test('导入设置后三个快照字段跟随箱内值，blackMids 就地覆盖不受影响', () async {
      setting.data
        ..[SettingBoxKey.defaultPicQa] = 6
        ..[SettingBoxKey.dynamicsWaterfallFlow] = false
        ..[SettingBoxKey.showMedal] = false;
      localCache.data[LocalCacheKey.blackMids] = <int>{1, 2};

      final gd = GlobalData();
      expect(gd.imgQuality, 6);
      expect(gd.dynamicsWaterfallFlow, isFalse);
      expect(gd.showMedal, isFalse);

      // 构造快照后改箱再导入，三个字段必须跟随新值（不重启）
      setting.data
        ..[SettingBoxKey.defaultPicQa] = 4
        ..[SettingBoxKey.dynamicsWaterfallFlow] = true
        ..[SettingBoxKey.showMedal] = true;

      final bytes = buildZip(
        buildArchiveEntries(
          settingBox: {
            SettingBoxKey.defaultPicQa: 4,
            SettingBoxKey.dynamicsWaterfallFlow: true,
            SettingBoxKey.showMedal: true,
          },
        ),
      );
      final message = await ConfigArchive.import(bytes, onWarning: (_) async => true);
      expect(message, isEmpty);

      expect(gd.imgQuality, 4, reason: '导入后 imgQuality 必须跟随箱内值');
      expect(gd.dynamicsWaterfallFlow, isTrue, reason: '导入后必须跟随箱内值');
      expect(gd.showMedal, isTrue, reason: '导入后必须跟随箱内值');

      // blackMids 正对照：黑名单不在归档里时保持原引用与原内容
      expect(gd.blackMids, containsAll(<int>[1, 2]));
    });
  });

  group('F3-13 Grid.smallCardWidth', () {
    test('改箱后同一进程内 getter 立即跟随（不再快照）', () {
      setting.data[SettingBoxKey.smallCardWidth] = 300.0;
      expect(Grid.smallCardWidth, 300.0);

      setting.data[SettingBoxKey.smallCardWidth] = 180.0;
      expect(Grid.smallCardWidth, 180.0, reason: '必须是惰性读 Pref 的 getter');
    });
  });
}
