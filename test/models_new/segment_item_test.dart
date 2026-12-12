// B3-05：`segment` / `videoDuration` 的秒 ↔ 毫秒契约。
//
// 同一个类里有两套同名键不同单位的 JSON：
// - 接口 JSON：秒（`fromJson` / `fromPgcJson`）；
// - 缓存 JSON：毫秒（`toJson` / `fromNormalizedJson`，`fromCache` 走后者）。
//
// 因此「缓存往返」必须走 `fromNormalizedJson(toJson())`；`fromJson(toJson())` 会把
// 毫秒再乘 1000（1000 倍错位）。本文件把这两条都钉住：
// - 谁把缓存读法改成秒口径（或把 `toJson` 改成写秒），第一条红；
// - 谁把 `fromJson` 的秒→毫秒换算去掉（或改成直读），第二条红。

import 'package:piliplusplus/models_new/sponsor_block/segment_item.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('接口 JSON 是秒：fromJson 统一乘 1000 存毫秒', () {
    final item = SegmentItemModel.fromJson(<String, dynamic>{
      'cid': '1',
      'category': 'sponsor',
      'actionType': 'skip',
      'segment': [1, 2.5],
      'UUID': 'u1',
      'videoDuration': 10,
      'votes': 3,
    });

    expect(item.segment, [1000, 2500], reason: '秒 → 毫秒，小数也要四舍五入');
    expect(item.videoDuration, 10000);
    expect(item.category, 'sponsor');
    expect(item.uuid, 'u1');
    expect(item.votes, 3);
  });

  test('fromPgcJson 的 start/end 同样是秒', () {
    final item = SegmentItemModel.fromPgcJson(
      {'clipType': 'CLIP_TYPE_OP', 'start': 0.5, 'end': 12},
      600,
    );

    expect(item.segment, [500, 12000]);
    expect(item.category, 'intro');
    expect(item.uuid, '');
  });

  test('缓存往返（toJson → fromNormalizedJson）时间单位一致，不丢字段', () {
    final cached = SegmentItemModel(
      cid: '1',
      category: 'sponsor',
      actionType: 'skip',
      segment: const [1000, 2500],
      uuid: 'u1',
      videoDuration: 10000,
      votes: 3,
    );

    final restored = SegmentItemModel.fromNormalizedJson(cached.toJson());

    expect(restored.segment, cached.segment, reason: '毫秒直读，不能再乘 1000');
    expect(restored.videoDuration, cached.videoDuration);
    expect(restored.cid, cached.cid);
    expect(restored.category, cached.category);
    expect(restored.actionType, cached.actionType);
    expect(restored.uuid, cached.uuid);
    expect(restored.votes, cached.votes);
  });

  test('fromCache 就是 fromNormalizedJson：entry.json 里的 segments 读得回来', () {
    final cached = SegmentItemModel(
      category: 'sponsor',
      segment: const [1000, 2500],
      uuid: 'u1',
    );

    final list = SegmentItemModel.fromCache([cached.toJson()]);

    expect(list, hasLength(1));
    expect(list!.single.segment, [1000, 2500]);
    expect(SegmentItemModel.fromCache(null), isNull);
  });

  test('单位契约：fromJson 与 toJson 不配对（毫秒再乘 1000 = 1000 倍错位）', () {
    final cached = SegmentItemModel(
      category: 'sponsor',
      segment: const [1000, 2500],
      uuid: 'u1',
      videoDuration: 10000,
    );

    final wrongly = SegmentItemModel.fromJson(cached.toJson());

    expect(
      wrongly.segment,
      isNot(cached.segment),
      reason:
          '若这里相等，说明有人把 fromJson 的秒口径改成了缓存口径 —— '
          '接口返回会小 1000 倍（段显示在第 1 秒）',
    );
    expect(wrongly.segment, [1000000, 2500000]);
    expect(wrongly.videoDuration, 10000000);
  });
}
