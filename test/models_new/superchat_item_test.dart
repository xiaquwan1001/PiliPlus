// B3-13：`SuperChatItem.fromJson` 的确定性 + 缺字段容错。
//
// 旧实现的三个问题：
// 1. `id: safeToInt(json['id']) ?? Utils.random.nextInt(...)`：同一笔 SuperChat 两次
//    解析得到不同 id ⇒ `ValueKey(item.id)` / 按 id 撤回都错位（同一笔在列表里两条）。
// 2. `uid / start_time / end_time / ts` 用 `!`：字段缺失直接抛。
// 3. `price` / `message` / `token` 是隐式 downcast：类型漂移即抛。

import 'dart:io';

import 'package:piliplusplus/models_new/live/live_superchat/item.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:piliplusplus/utils/storage_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// 服务端偶发不给 `id` 的推送形状。
Map<String, dynamic> scJson({String message = 'm'}) => <String, dynamic>{
  'uid': 7,
  'price': 66,
  'start_time': 1700000000,
  'end_time': 1700000060,
  'message': message,
  'user_info': {'face': 'f', 'uname': 'uname'},
  'token': 'tk',
  'ts': 1700000000,
  'uinfo': {
    'medal': {'name': 'M', 'level': 3, 'id': 1, 'ruid': 2},
  },
};

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('superchat_item_test_');
    Hive.init(tempDir.path);
    // `fromJson` 读 `GlobalData()`：它的构造要 setting / video / localCache 三个箱
    // （showMedal / picQuality / blackMids）。注入后才能在纯 Dart 里跑。
    final setting = await Hive.openBox<dynamic>('setting');
    // 预置 `horizontalScreen`：否则 `Pref.dynamicsWaterfallFlow` 会去问
    // `DeviceUtils.isTablet`（要 WidgetsBinding 的 view），纯 Dart 单测里没意义。
    await setting.put(SettingBoxKey.horizontalScreen, false);
    GStorage.setting = setting;
    GStorage.video = await Hive.openBox<dynamic>('video');
    GStorage.localCache = await Hive.openBox<dynamic>('localCache');
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  test('缺 id：同一 payload 两次解析得到同一个 id（不随机）', () {
    final a = SuperChatItem.fromJson(scJson(), 100);
    final b = SuperChatItem.fromJson(scJson(), 100);

    expect(a.id, b.id, reason: '随机兜底会让同一笔 SuperChat 在列表里成为两条');
    expect(a.id, isNonNegative);
  });

  test('缺 id：不同内容 / 不同房间派生的 id 不同', () {
    final a = SuperChatItem.fromJson(scJson(), 100);
    final b = SuperChatItem.fromJson(scJson(message: 'other'), 100);
    final c = SuperChatItem.fromJson(scJson(), 200);

    expect(a.id, isNot(b.id));
    expect(a.id, isNot(c.id));
  });

  test('给了 id 就用它（派生兜底不覆盖真实值）', () {
    final item = SuperChatItem.fromJson({...scJson(), 'id': 987654321}, 100);

    expect(item.id, 987654321);
  });

  test('缺 uid / start_time / end_time / ts：不抛，回 0', () {
    final item = SuperChatItem.fromJson({'message': 'm'}, 100);

    expect(item.uid, 0);
    expect(item.startSime, 0);
    expect(item.endTime, 0);
    expect(item.ts, 0);
    expect(item.price, 0);
    expect(item.token, '');
    expect(item.message, 'm');
  });

  test('类型漂移：价格是字符串、消息是数字也不抛', () {
    final item = SuperChatItem.fromJson({
      ...scJson(),
      'price': '66',
      'message': 123,
      'uid': '7',
    }, 100);

    expect(item.price, 66);
    expect(item.uid, 7);
    expect(item.message, '', reason: '非字符串消息按空串处理，不能崩');
  });
}
