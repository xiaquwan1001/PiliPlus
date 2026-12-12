import 'package:piliplusplus/models/common/sponsor_block/segment_type.dart';
import 'package:piliplusplus/utils/extension/iterable_ext.dart';
import 'package:flutter/foundation.dart' show kDebugMode;

/// 时间单位的两种形状（B3-05，别混用）：
///
/// - **接口 JSON = 秒**：[SegmentItemModel.fromJson] / [SegmentItemModel.fromPgcJson]
///   只吃这两种，内部统一乘 1000 存成毫秒；
/// - **缓存 JSON = 毫秒**：[SegmentItemModel.toJson] 写出的是毫秒，读回来必须走
///   [SegmentItemModel.fromNormalizedJson]（即 [SegmentItemModel.fromCache]）。
///
/// 两者键名相同但单位不同（历史原因），所以 `fromJson(toJson())` 会把毫秒再乘
/// 1000，**只能**配对 `fromNormalizedJson(toJson())`。改 `entry.json` 的存储形状
/// 会让已落盘的缓存整体错 1000 倍，所以这里不动格式，只把契约写清楚并由
/// `test/models_new/segment_item_test.dart` 钉住。
class SegmentItemModel {
  String? cid;
  String category;
  String? actionType;
  List<int> segment;
  String uuid;
  num? videoDuration;
  int? votes;

  SegmentItemModel({
    this.cid,
    required this.category,
    this.actionType,
    required this.segment,
    required this.uuid,
    this.videoDuration,
    this.votes,
  });

  /// 接口原始 JSON：`segment` / `videoDuration` 都是**秒**。
  factory SegmentItemModel.fromJson(Map<String, dynamic> json) =>
      SegmentItemModel(
        cid: json["cid"],
        category: json["category"],
        actionType: json["actionType"],
        segment: (json["segment"] as List)
            .map((e) => secondsToMillis(e as num))
            .toList(),
        uuid: json["UUID"],
        videoDuration: json["videoDuration"] == null
            ? null
            : secondsToMillis(json["videoDuration"] as num),
        votes: json["votes"],
      );

  factory SegmentItemModel.fromPgcJson(
    Map<String, dynamic> json,
    num? videoDuration,
  ) => SegmentItemModel(
    category: switch (json['clipType']) {
      'CLIP_TYPE_OP' => SegmentType.intro.name,
      'CLIP_TYPE_ED' => SegmentType.outro.name,
      _ => SegmentType.sponsor.name,
    },
    segment: [
      secondsToMillis(json['start'] as num),
      secondsToMillis(json['end'] as num),
    ],
    uuid: '',
    videoDuration: videoDuration,
  );

  /// 缓存形状：时间字段已经是**毫秒**（注释见类头）。
  Map<String, dynamic> toJson() => {
    'cid': ?cid,
    'category': category,
    'actionType': ?actionType,
    'segment': segment,
    'UUID': uuid,
    'videoDuration': ?videoDuration,
    'votes': ?votes,
  };

  /// 缓存 JSON（毫秒）—— `toJson` 的配对入口，不要用它读接口返回。
  factory SegmentItemModel.fromNormalizedJson(Map<String, dynamic> json) =>
      SegmentItemModel(
        cid: json["cid"],
        category: json["category"],
        actionType: json["actionType"],
        segment: (json["segment"] as List).fromCast<int>(),
        uuid: json["UUID"],
        videoDuration: json["videoDuration"],
        votes: json["votes"],
      );

  static List<SegmentItemModel>? fromCache(dynamic segments) {
    if (segments == null) return null;
    try {
      return (segments as List?)
          ?.map((e) => SegmentItemModel.fromNormalizedJson(e))
          .toList();
    } catch (_) {
      if (kDebugMode) rethrow;
    }
    return null;
  }
}

/// 接口的秒 → 缓存的毫秒（唯一的换算处，两个入口都用它）。
int secondsToMillis(num seconds) => (seconds * 1000).round();
