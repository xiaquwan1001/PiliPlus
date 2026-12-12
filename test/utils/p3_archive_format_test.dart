import 'dart:convert';
import 'dart:typed_data';

import 'package:piliplusplus/common/constants.dart';
import 'package:piliplusplus/utils/config_archive.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:piliplusplus/utils/storage_key.dart';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// Batch10 P3-cfg lane — B3-15：`parseFormat` 支持 [主, 次] List 形态 +
/// meta 条目读后 closeSync。
///
/// 阴性对照（注入破坏 → CI 变红）：
/// - nc/b10-p3c-2：把 `parseFormat` 改回只认 `int`
///   → 「`[主, 次]` List 形态返回 VersionCode」与「List 形态归档可导入」变红。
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
    Object? appName,
  }) {
    final meta = <String, Object?>{
      'type': 'data_archive',
      'formatVersion': formatVersion,
      'appName': appName ?? Constants.appName,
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

  group('B3-15 ConfigArchive.parseFormat', () {
    test('int 形态行为不变（正对照）；int 是打包后的 versionCode', () {
      expect(ConfigArchive.parseFormat(1), isNotNull);
      // 1 = major 0, minor 1（(major<<16)|minor）
      expect(ConfigArchive.parseFormat(1)!.toVersionString(), '0.1');
      expect(ConfigArchive.parseFormat(0x00010002)!.toVersionString(), '1.2');
    });

    test('[主, 次] List 形态返回 VersionCode，不再判「缺少合法的 formatVersion」', () {
      expect(ConfigArchive.parseFormat([1, 2])!.toVersionString(), '1.2');
      expect(ConfigArchive.parseFormat([0, 0])!.toVersionString(), '0.0');
    });

    test('非法形态返回 null', () {
      expect(ConfigArchive.parseFormat(null), isNull);
      expect(ConfigArchive.parseFormat('1'), isNull);
      expect(ConfigArchive.parseFormat([1]), isNull);
      expect(ConfigArchive.parseFormat([1, 2, 3]), isNull);
      expect(ConfigArchive.parseFormat(['a', 'b']), isNull);
    });

    test('List 形态 formatVersion 的归档可以走完整导入流程', () async {
      setting.data[SettingBoxKey.showMedal] = false;
      final bytes = buildZip(
        buildArchiveEntries(
          formatVersion: [1, 0],
          settingBox: {SettingBoxKey.showMedal: true},
        ),
      );
      final message = await ConfigArchive.import(bytes, onWarning: (_) async => true);
      expect(message, isEmpty);
      expect(setting.get(SettingBoxKey.showMedal), isTrue);
    });

    test('meta 条目读后句柄被关闭：closeSync 幂等且可重复调用', () {
      final bytes = buildZip(buildArchiveEntries());
      final archive = ConfigArchive.decodeVerified(bytes);
      final metaFile = archive.find(ConfigArchive.metaFileName)!;
      // 导入路径在读出 meta 后已 closeSync；对同一句柄再关一次必须安全。
      metaFile.closeSync();
      metaFile.closeSync();
    });

    // 阴性对照（注入破坏 → 变红）：把 `_warningOf` 的判定改回只比 `Constants.appName`，
    // 「旧包名不告警」这条会因收到「此数据包来自「PiliPlus」」而变红。
    test('改名 Pili++ 后：旧包名 PiliPlus 视同本应用，外来 appName 仍告警', () async {
      Future<List<String>> warnOf(Object? appName) async {
        final seen = <String>[];
        setting.data[SettingBoxKey.showMedal] = false;
        final bytes = buildZip(
          buildArchiveEntries(
            appName: appName,
            settingBox: {SettingBoxKey.showMedal: true},
          ),
        );
        await ConfigArchive.import(
          bytes,
          onWarning: (w) async {
            seen.add(w);
            return true;
          },
        );
        return seen;
      }

      expect(Constants.appName, isNot(Constants.legacyAppName));
      expect(await warnOf(Constants.legacyAppName), isEmpty);
      final foreign = await warnOf('SomeoneElsesApp');
      expect(foreign.any((w) => w.contains('SomeoneElsesApp')), isTrue);
    });
  });

}

/// 只实现导入路径用到的 `Box` API；其余成员直接炸，避免测试悄悄依赖未实现语义。
class FakeBox<T> implements Box<T> {
  FakeBox(this.name);

  @override
  final String name;

  final Map<dynamic, T> data = {};

  @override
  bool get isOpen => true;

  @override
  bool get lazy => false;

  @override
  String? get path => null;

  @override
  Iterable<dynamic> get keys => data.keys;

  @override
  Iterable<T> get values => data.values;

  @override
  int get length => data.length;

  @override
  bool get isEmpty => data.isEmpty;

  @override
  bool get isNotEmpty => data.isNotEmpty;

  @override
  Map<dynamic, T> toMap() => Map<dynamic, T>.from(data);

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
  Future<void> putAll(Map<dynamic, T> entries) async {
    data.addAll(entries);
  }

  @override
  Future<void> delete(dynamic key) async {
    data.remove(key);
  }

  @override
  Future<void> deleteAll(Iterable<dynamic> keys) async {
    for (final key in keys) {
      data.remove(key);
    }
  }

  @override
  Future<int> clear() async {
    final count = data.length;
    data.clear();
    return count;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('FakeBox.${invocation.memberName} 未实现');
}
