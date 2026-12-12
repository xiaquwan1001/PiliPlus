// B3-11：`DanmakuMsg.toJson` 的输出必须是**真正的 JSON 结构**。
//
// 旧实现 `'emots': ?emots` 直接把 `Map<String, BaseEmote>` 对象塞进结果 Map：
// 键值对里躺的是 `BaseEmote` 实例，不是 Map。`jsonEncode` 之所以没当场炸，
// 只是因为 dart:convert 的 `toEncodable` 默认实现会回落调 `o.toJson()`
// （隐式、动态派发）—— 换成不经 `toEncodable` 的消费者就炸：
// `Isolate.run` 传这份 Map、或任何严格编码器。序列化结果里不该有活对象。
//
// `fromPrefetch` 要读 `GlobalData().showMedal`（Hive 箱），本文件不驱动那条路径，
// 只钉住「emots 的值是 Map + 展开后可读回字段」这个契约。

import 'dart:convert';

import 'package:piliplusplus/models/model_owner.dart';
import 'package:piliplusplus/models_new/live/live_danmaku/danmaku_msg.dart';
import 'package:piliplusplus/models_new/live/live_danmaku/live_emote.dart';
import 'package:piliplusplus/pages/danmaku/danmaku_model.dart';
import 'package:flutter_test/flutter_test.dart';

DanmakuMsg buildMsg() => DanmakuMsg(
  name: 'u',
  text: 'hi',
  emots: {
    '1': BaseEmote.fromJson({
      'url': 'http://e/1.png',
      'emoticon_unique': 'room_1_1',
      'width': 20,
      'height': 24,
    }),
  },
  uemote: BaseEmote.fromJson({
    'url': 'http://e/u.png',
    'emoticon_unique': 'official_1',
    'width': 30,
  }),
  reply: Owner(mid: 42, name: 'r'),
  extra: const LiveDanmaku(id: 'd1', mid: 7, dmType: 1, ts: 100, ct: 200),
);

void main() {
  test('toJson 里 emots 的值是 Map，不是 BaseEmote 活对象', () {
    final msg = buildMsg();

    expect(() => jsonEncode(msg.toJson()), returnsNormally);

    final json = msg.toJson();
    expect(json['emots'], isA<Map<String, dynamic>>());
    expect(json['emots']['1'], isA<Map<String, dynamic>>());
  });

  test('emots 与 uemote 的字段被真正展开（能读回 url / emoticon_unique）', () {
    final decoded =
        jsonDecode(jsonEncode(buildMsg().toJson())) as Map<String, dynamic>;

    expect(decoded['emots']['1']['emoticon_unique'], 'room_1_1');
    expect(decoded['emots']['1']['url'], 'http://e/1.png');
    expect(decoded['emots']['1']['width'], 20);
    expect(decoded['uemote']['emoticon_unique'], 'official_1');
    expect(decoded['name'], 'u');
    expect(decoded['text'], 'hi');
    expect(decoded['reply']['mid'], 42);
    expect(decoded['extra']['id'], 'd1');
  });

  test('没有表情 / 回复时这些键被省略（不写 null 进 JSON）', () {
    const msg = DanmakuMsg(
      name: 'u',
      text: 'plain',
      extra: LiveDanmaku(id: 'd2', mid: 7, dmType: 1, ts: 1, ct: 2),
    );

    final json = msg.toJson();
    expect(json.containsKey('emots'), isFalse);
    expect(json.containsKey('uemote'), isFalse);
    expect(json.containsKey('reply'), isFalse);
    expect(json.containsKey('medal'), isFalse);
    expect(() => jsonEncode(json), returnsNormally);
  });
}
