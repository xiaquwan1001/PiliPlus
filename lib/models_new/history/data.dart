import 'package:piliplusplus/models_new/history/list.dart';
import 'package:piliplusplus/models_new/history/tab.dart';

/// 服务端翻页游标（B 站 history 接口的 `cursor` 对象）。
/// fromJson 容错：缺失 / null / 类型不符一律得到 null 字段，不得抛异常。
class HistoryCursor {
  int? max;
  int? viewAt;
  String? business;

  HistoryCursor({this.max, this.viewAt, this.business});

  static int? _toInt(dynamic v) => v is int ? v : (v is num ? v.toInt() : null);

  factory HistoryCursor.fromJson(dynamic json) {
    if (json is! Map) return HistoryCursor();
    return HistoryCursor(
      max: _toInt(json['max']),
      viewAt: _toInt(json['view_at']),
      business: json['business'] is String ? json['business'] as String : null,
    );
  }

  bool get isEmpty => max == null && viewAt == null;

  /// 与上一个 cursor 比较：max / viewAt 均未变化视为「未前进」。
  bool notAdvancedFrom(HistoryCursor? prev) {
    if (prev == null) return false;
    return max == prev.max && viewAt == prev.viewAt;
  }
}

class HistoryData {
  List<HistoryTab>? tab;
  List<HistoryItemModel>? list;
  HistoryCursor? cursor;

  HistoryData({this.tab, this.list, this.cursor});

  factory HistoryData.fromJson(Map<String, dynamic> json) => HistoryData(
    tab: (json['tab'] as List<dynamic>?)
        ?.map((e) => HistoryTab.fromJson(e as Map<String, dynamic>))
        .toList(),
    list: (json['list'] as List<dynamic>?)
        ?.map((e) => HistoryItemModel.fromJson(e as Map<String, dynamic>))
        .toList(),
    cursor: json['cursor'] == null
        ? null
        : HistoryCursor.fromJson(json['cursor']),
  );
}
