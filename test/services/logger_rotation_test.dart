import 'dart:io';

import 'package:PiliPlus/services/logger.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const int kib = 1024;

void main() {
  group('shouldRotateLog', () {
    final now = DateTime(2026, 12, 10, 12);

    test('未超大小且同一天不轮转', () {
      expect(
        shouldRotateLog(
          sizeBytes: 100,
          lastModified: DateTime(2026, 12, 10, 3),
          now: now,
          maxBytes: 1000,
        ),
        isFalse,
      );
    });

    test('达到单份上限即轮转', () {
      expect(
        shouldRotateLog(
          sizeBytes: 1000,
          lastModified: DateTime(2026, 12, 10, 3),
          now: now,
          maxBytes: 1000,
        ),
        isTrue,
      );
    });

    test('空文件即使跨天也不轮转', () {
      expect(
        shouldRotateLog(
          sizeBytes: 0,
          lastModified: DateTime(2026, 12, 1),
          now: now,
          maxBytes: 1 << 20,
        ),
        isFalse,
        reason: '没有日志内容时不产空分卷',
      );
    });

    test('跨天轮转（按天分卷）', () {
      expect(
        shouldRotateLog(
          sizeBytes: 10,
          lastModified: DateTime(2026, 12, 9, 23, 59),
          now: now,
          maxBytes: 1 << 20,
        ),
        isTrue,
      );
      expect(
        shouldRotateLog(
          sizeBytes: 10,
          lastModified: DateTime(2025, 12, 10, 12),
          now: now,
          maxBytes: 1 << 20,
        ),
        isTrue,
        reason: '跨年也算跨天',
      );
    });
  });

  group('rotateLogIfNeeded', () {
    late Directory root;
    late String base;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('pili_log_test');
      base = p.join(root.path, '.pili_logs.json');
    });

    tearDown(() async {
      if (root.existsSync()) await root.delete(recursive: true);
    });

    File writeLog(String content) => File(base)..writeAsStringSync(content);

    test('超过单份上限时轮转为 .1', () async {
      writeLog('x' * (2 * kib));

      final rotated = await rotateLogIfNeeded(basePath: base, maxBytes: kib);

      expect(rotated, isTrue);
      expect(File(base).existsSync(), isFalse, reason: '当前文件应已改名');
      expect(File('$base.1').existsSync(), isTrue);
      expect(File('$base.1').lengthSync(), 2 * kib, reason: '历史分卷内容完整');
    });

    test('未超上限且同一天不动文件', () async {
      writeLog('y' * 10);

      final rotated = await rotateLogIfNeeded(basePath: base, maxBytes: kib);

      expect(rotated, isFalse);
      expect(File(base).existsSync(), isTrue);
      expect(File('$base.1').existsSync(), isFalse);
    });

    test('跨天触发轮转', () async {
      // 跨天判定只看文件最后修改日，这里把 mtime 推回两天前
      File(base)
        ..writeAsStringSync('z' * 10)
        ..setLastModifiedSync(DateTime.now().subtract(const Duration(days: 2)));

      final rotated = await rotateLogIfNeeded(basePath: base, maxBytes: kib);

      expect(rotated, isTrue);
      expect(File(base).existsSync(), isFalse);
      expect(File('$base.1').existsSync(), isTrue);
    });

    test('只保留 keepCount 份历史，超额旧分卷被丢弃', () async {
      writeLog('current');
      File('$base.1').writeAsStringSync('v1');
      File('$base.2').writeAsStringSync('v2');
      File('$base.3').writeAsStringSync('v3');

      await rotateLogFiles(base, keepCount: 3);

      expect(File('$base.1').readAsStringSync(), 'current');
      expect(File('$base.2').readAsStringSync(), 'v1');
      expect(File('$base.3').readAsStringSync(), 'v2');
      expect(File('$base.4').existsSync(), isFalse, reason: '超出 3 份不得残留');
      expect(File(base).existsSync(), isFalse);
    });

    test('既有超额分卷在轮转时清掉', () async {
      writeLog('current');
      File('$base.1').writeAsStringSync('v1');
      File('$base.4').writeAsStringSync('v4');

      await rotateLogFiles(base, keepCount: 2);

      expect(File('$base.1').readAsStringSync(), 'current');
      expect(File('$base.2').readAsStringSync(), 'v1');
      expect(File('$base.4').existsSync(), isFalse);
    });
  });

  group('deleteRotatedLogFiles', () {
    late Directory root;
    late String base;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('pili_log_clear_test');
      base = p.join(root.path, '.pili_logs.json');
    });

    tearDown(() async {
      if (root.existsSync()) await root.delete(recursive: true);
    });

    test('清空日志时一并删掉历史分卷', () async {
      File(base).writeAsStringSync('current');
      File('$base.1').writeAsStringSync('v1');
      File('$base.2').writeAsStringSync('v2');
      final other = File('$base.bak')..writeAsStringSync('keep');

      await deleteRotatedLogFiles(base);

      expect(File('$base.1').existsSync(), isFalse);
      expect(File('$base.2').existsSync(), isFalse);
      expect(File(base).existsSync(), isTrue, reason: '当前文件由 clearLogs 自己清空');
      expect(other.existsSync(), isTrue, reason: '非分卷后缀不动');
    });
  });
}
