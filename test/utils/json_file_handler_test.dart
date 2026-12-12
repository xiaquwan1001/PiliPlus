import 'dart:convert';
import 'dart:io';

import 'package:piliplusplus/utils/json_file_handler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// 模拟一次真实写盘失败：async 内 await 之后抛出（不是同步抛）。
Future<RandomAccessFile> _failWrite(RandomAccessFile raf) async {
  await Future<void>.delayed(Duration.zero);
  throw StateError('第一步写盘失败');
}

/// 计数用假句柄：只实现被测代码真正会调的成员，其余交给 `noSuchMethod` 抛错。
class _CountingRandomAccessFile implements RandomAccessFile {
  _CountingRandomAccessFile({this.closeThrows = false});

  final bool closeThrows;
  int closeCalls = 0;
  final List<String> writes = [];

  @override
  String get path => 'fake-log';

  @override
  Future<RandomAccessFile> close() async {
    closeCalls++;
    if (closeThrows) throw const FileSystemException('File closed');
    return this;
  }

  @override
  Future<RandomAccessFile> flush() async => this;

  @override
  Future<RandomAccessFile> writeString(
    String string, {
    Encoding encoding = utf8,
  }) async {
    writes.add(string);
    return this;
  }

  @override
  Future<RandomAccessFile> writeFrom(
    List<int> buffer, [
    int start = 0,
    int? end,
  ]) async => this;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      super.noSuchMethod(invocation);
}

/// B2-15≡B3-09：`JsonFileHandler._future` 一次失败永久毒化 ⇒ 日志从此静默失效。
///
/// 下面的用例都不碰 `LoggerUtils.getLogsPath()`（单测里没有 path_provider），
/// 而是通过 `setFutureForTest` / `setOpenLogForTest` 注入真实文件句柄。
void main() {
  group('JsonFileHandler.add', () {
    late Directory root;
    late String path;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('pili_jfh_test');
      path = p.join(root.path, '.pili_logs.json');
    });

    tearDown(() async {
      JsonFileHandler.setOpenLogForTest(null);
      if (root.existsSync()) await root.delete(recursive: true);
    });

    /// 给静态链一个真实（可写）的追加句柄。
    Future<void> primeHandle() async {
      final raf = await File(path).open(mode: FileMode.writeOnlyAppend);
      await JsonFileHandler.setFutureForTest(Future.value(raf));
    }

    test('首次写入抛错后，下一次 add 仍执行且成功', () async {
      await primeHandle();
      JsonFileHandler.setOpenLogForTest(
        () => File(path).open(mode: FileMode.writeOnlyAppend),
      );

      await expectLater(
        JsonFileHandler.add(_failWrite),
        throwsA(isA<StateError>()),
        reason: '失败必须让调用方看得见（rotateNow/handle 要记日志）',
      );

      // 关键断言：链已自愈，不会再被上一次失败短路
      await JsonFileHandler.add((raf) => raf.writeString('after-poison\n'));

      expect(
        File(path).readAsStringSync(),
        contains('after-poison'),
        reason: '一次失败不得让后续日志全部丢失',
      );
    });

    test('阳性对照：未出错时连续写 3 条都在', () async {
      await primeHandle();

      for (var i = 1; i <= 3; i++) {
        await JsonFileHandler.add((raf) => raf.writeString('line$i\n'));
      }

      final content = File(path).readAsStringSync();
      expect(content, contains('line1\n'));
      expect(content, contains('line2\n'));
      expect(content, contains('line3\n'));
    });

    test('串行语义不变：add 返回的 future 完成时内容已落盘', () async {
      await primeHandle();

      await JsonFileHandler.add((raf) => raf.writeString('serial\n'));

      expect(File(path).readAsStringSync(), 'serial\n');
    });
  });

  /// B2-15 残余：`_reopen()` 每次失败都开新句柄却不关旧的 ⇒ 连续失败累积 fd。
  group('JsonFileHandler._reopen', () {
    late Directory root;
    late String path;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('pili_jfh_reopen_test');
      path = p.join(root.path, '.pili_logs.json');
    });

    tearDown(() async {
      JsonFileHandler.setOpenLogForTest(null);
      if (root.existsSync()) await root.delete(recursive: true);
    });

    test('写失败后重开：旧句柄被关掉 1 次，后续 add 落在新句柄上', () async {
      final broken = _CountingRandomAccessFile();
      await JsonFileHandler.setFutureForTest(Future.value(broken));
      JsonFileHandler.setOpenLogForTest(
        () => File(path).open(mode: FileMode.writeOnlyAppend),
      );

      await expectLater(
        JsonFileHandler.add(_failWrite),
        throwsA(isA<StateError>()),
        reason: '失败仍需让调用方看得见',
      );

      expect(
        broken.closeCalls,
        1,
        reason: '坏句柄的 fd 必须关掉，否则连续失败会累积',
      );
      expect(broken.writes, isEmpty, reason: '失败的那次写不该落到旧句柄上');

      await JsonFileHandler.add((raf) => raf.writeString('after-reopen\n'));

      expect(
        File(path).readAsStringSync(),
        contains('after-reopen'),
        reason: '重开后链上的句柄必须可写',
      );
    });

    test('旧句柄 close 抛错时不影响重开', () async {
      final dead = _CountingRandomAccessFile(closeThrows: true);
      await JsonFileHandler.setFutureForTest(Future.value(dead));
      JsonFileHandler.setOpenLogForTest(
        () => File(path).open(mode: FileMode.writeOnlyAppend),
      );

      await expectLater(
        JsonFileHandler.add(_failWrite),
        throwsA(isA<StateError>()),
      );

      await JsonFileHandler.add((raf) => raf.writeString('still-alive\n'));

      expect(dead.closeCalls, 1, reason: '仍然尝试过关旧句柄');
      expect(File(path).readAsStringSync(), contains('still-alive'));
    });
  });
}
