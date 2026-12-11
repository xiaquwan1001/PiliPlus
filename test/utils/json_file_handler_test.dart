import 'dart:io';

import 'package:PiliPlus/utils/json_file_handler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// 模拟一次真实写盘失败：async 内 await 之后抛出（不是同步抛）。
Future<RandomAccessFile> _failWrite(RandomAccessFile raf) async {
  await Future<void>.delayed(Duration.zero);
  throw StateError('第一步写盘失败');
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
}
