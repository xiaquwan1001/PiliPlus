import 'package:hive_ce/hive.dart';

/// 测试用内存 `Box` 实现（Batch15 去重）。
///
/// 全仓 13 个测试文件曾各抄一份（7 份精简版 + 6 份完整版），语义漂移风险高：
/// 精简版没实现 `clear()`/`keys`，用到时才在 `noSuchMethod` 里炸。本实现是
/// 各副本的**超集**，需要注入写失败的用例给 [failOnKey] 赋值即可。
///
/// 未实现的成员由 [noSuchMethod] 直接抛错，避免测试悄悄依赖未实现语义。
class FakeBox<T> implements Box<T> {
  FakeBox([this.name = 'fake']);

  @override
  final String name;

  final Map<dynamic, T> data = {};

  /// 写到这里时抛错，用来模拟磁盘满 / 落盘失败。
  Object? failOnKey;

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
    if (failOnKey != null && key == failOnKey) {
      throw StateError('put 失败：$key');
    }
    data[key] = value;
  }

  @override
  Future<void> putAll(Map<dynamic, T> entries) async {
    for (final entry in entries.entries) {
      if (failOnKey != null && entry.key == failOnKey) {
        throw StateError('putAll 失败：${entry.key}');
      }
      data[entry.key] = entry.value;
    }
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
