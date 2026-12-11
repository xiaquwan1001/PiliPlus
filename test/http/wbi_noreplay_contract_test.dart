// wbi 重放开关的源码契约（B7-T6）——纯源码扫描，不联网。
//
// `Request.send` 命中风控码 -352 时默认会把请求**重放一次**。对写接口那是重复
// 提交（重复发弹幕 / 重复发动态），所以写调用点必须显式带
// `Request.wbiNoReplayExtra`：只作废旧 key，不重放。
//
// 契约：`lib/` 下每个走 `Request()` 出口、**带 wbi 签名**（参数里有 `w_rid`，
// 即调用点所在成员里出现过 `WbiSign.makSign` / `w_rid`）的写方法调用点
// （post / put / delete / patch），必须在 `options.extra` 里带
// `Request.wbiNoReplayExtra`；否则必须命中下面的白名单（逐条写理由）。
//
// 新增一个 wbi 写接口而不标 = 本测试必红；白名单条目失效（调用点没了 / 被删）
// 也会红，避免白名单变成永久豁免。
//
// 只读 GET 不在契约内：GET 重放是这套自愈机制的预期行为；GET 化的写接口
// （如 `ackSessionMsg` 标记已读）由「带开关的调用点必须是 wbi 请求」+ 正向
// 清单两条一起守住。

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 不做重放标记的 wbi 写调用点白名单：`<文件相对路径>|<第一个参数>` ⇒ 理由。
///
/// 键用「文件 + 接口常量」而不是行号：行号会随无关改动漂移，键不该跟着动。
const Map<String, String> _whitelist = {
  'lib/http/live.dart|Api.liveTraceE':
      '直播轨迹 / 在线时长打点（遥测上报）：重复上报只是多一条打点，不改变任何'
      '业务状态（幂等观测），重放不会造成重复提交。仍属「待标」——见 B7 报告的漏标清单。',
  'lib/http/live.dart|Api.liveTraceX':
      '同上：直播轨迹 benchmark 打点（遥测上报），重放无业务副作用。待下一批补标记。',
};

/// 正向清单：现网应带 `wbiNoReplayExtra` 的 wbi 调用点（7 处，含 1 处 GET 化写）。
///
/// 扫描器一旦因为重构 / 正则失效而漏扫，这里会先红。
const List<String> _expectedMarkedSites = [
  'lib/http/live.dart|Api.sendLiveMsg',
  'lib/http/live.dart|Api.liveLikeReport',
  'lib/http/dynamics.dart|Api.editDyn',
  'lib/http/msg.dart|HttpString.tUrl + Api.createTextDynamic',
  'lib/http/msg.dart|HttpString.tUrl + Api.removeMsg',
  'lib/http/msg.dart|HttpString.tUrl + Api.setTop',
  'lib/http/msg.dart|Api.ackSessionMsg',
];

/// 走 `Request()` 出口的写方法（GET 不在此列，见文件头）。
const Set<String> _writeMethods = {'post', 'put', 'delete', 'patch'};

const String _noReplayMarker = 'wbiNoReplayExtra';

class _CallSite {
  _CallSite({
    required this.path,
    required this.line,
    required this.method,
    required this.target,
    required this.wbiSigned,
    required this.noReplay,
  });

  final String path;
  final int line;
  final String method;

  /// 第一个实参（接口常量 / URL 表达式），白名单与正向清单的键。
  final String target;
  final bool wbiSigned;
  final bool noReplay;

  String get key => '$path|$target';
  bool get isWrite => _writeMethods.contains(method);

  @override
  String toString() => '$path:$line $method($target)';
}

/// 一行源码的缩进宽度（tab 记 1）。
int _indentOf(String line) {
  var i = 0;
  while (i < line.length && (line[i] == ' ' || line[i] == '\t')) {
    i++;
  }
  return i;
}

/// 把注释与字符串**内容**抹成空格 / `x`，长度与行号保持不变。
///
/// 返回两个等长副本：
/// - `code`：注释抹成空格，字符串保留——用来找 `makSign` / `w_rid` 这类
///   也可能以字符串键形式出现的痕迹（如手工拼 `'w_rid': params['w_rid']`）；
/// - `masked`：字符串内容也抹掉——用来配对括号、切实参，不会被字符串里的
///   括号 / 逗号带偏。
({String code, String masked}) _neutralize(String src) {
  final code = src.split('');
  final masked = src.split('');
  var i = 0;
  while (i < src.length) {
    final c = src[i];
    if (c == '/' && i + 1 < src.length && src[i + 1] == '/') {
      while (i < src.length && src[i] != '\n') {
        code[i] = ' ';
        masked[i] = ' ';
        i++;
      }
      continue;
    }
    if (c == '/' && i + 1 < src.length && src[i + 1] == '*') {
      final start = i;
      i += 2;
      while (i + 1 < src.length && !(src[i] == '*' && src[i + 1] == '/')) {
        i++;
      }
      final end = i + 1 < src.length ? i + 1 : src.length - 1;
      for (var k = start; k <= end && k < src.length; k++) {
        if (src[k] != '\n') {
          code[k] = ' ';
          masked[k] = ' ';
        }
      }
      i = end + 1;
      continue;
    }
    if (c == "'" || c == '"') {
      final quote = c;
      var j = i + 1;
      while (j < src.length) {
        if (src[j] == r'\') {
          j += 2;
          continue;
        }
        if (src[j] == quote) break;
        j++;
      }
      for (var k = i + 1; k < j && k < src.length; k++) {
        if (src[k] != '\n') masked[k] = 'x';
      }
      i = j + 1;
      continue;
    }
    i++;
  }
  return (code: code.join(), masked: masked.join());
}

/// 扫描 `lib/` 下所有 `Request().<method>(...)` 调用点。
List<_CallSite> _scanCallSites() {
  final sites = <_CallSite>[];
  final files =
      Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

  final callHead = RegExp(
    r'Request\(\)\s*\.\s*(post|put|delete|patch|get)\s*\(',
  );

  for (final file in files) {
    final raw = file.readAsStringSync();
    final neutralized = _neutralize(raw);
    final code = neutralized.code;
    final masked = neutralized.masked;
    final rawLines = raw.split('\n');
    final codeLines = code.split('\n');

    for (final match in callHead.allMatches(masked)) {
      final openParen = match.end - 1;
      var depth = 0;
      var end = -1;
      for (var i = openParen; i < masked.length; i++) {
        final c = masked[i];
        if (c == '(') depth++;
        if (c == ')') {
          depth--;
          if (depth == 0) {
            end = i;
            break;
          }
        }
      }
      if (end < 0) continue;

      // 第一个实参（顶层逗号之前）。
      var argDepth = 0;
      var argEnd = end;
      for (var i = openParen; i <= end; i++) {
        final c = masked[i];
        if (c == '(' || c == '[' || c == '{') argDepth++;
        if (c == ')' || c == ']' || c == '}') argDepth--;
        if (c == ',' && argDepth == 1) {
          argEnd = i;
          break;
        }
      }
      final target = code
          .substring(openParen + 1, argEnd)
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();

      final line = '\n'.allMatches(raw.substring(0, match.start)).length + 1;

      // 所在成员：往回找第一条缩进 ≤ 2 的非空非注释续行（类成员缩进 2，
      // 顶层成员缩进 0；多行签名的续行缩进 ≥ 4）。
      var startLine = line - 1;
      for (var j = line - 2; j >= 0; j--) {
        final l = rawLines[j];
        if (l.trim().isEmpty || l.trim().startsWith('*')) continue;
        if (_indentOf(l) <= 2) {
          startLine = j;
          break;
        }
      }
      final scope =
          '${codeLines.skip(startLine).take(line - 1 - startLine).join('\n')}'
          '${code.substring(match.start, end + 1)}';

      sites.add(
        _CallSite(
          path: file.path,
          line: line,
          method: match.group(1)!,
          target: target,
          wbiSigned: scope.contains('makSign') || scope.contains('w_rid'),
          noReplay: scope.contains(_noReplayMarker),
        ),
      );
    }
  }
  return sites;
}

void main() {
  final sites = _scanCallSites();

  test('扫描器本身有效：能扫到调用点，且认出了带开关的写接口', () {
    expect(sites, isNotEmpty, reason: '一个调用点都扫不到 ⇒ 扫描器/路径失效');
    final marked = sites.where((s) => s.noReplay).map((s) => s.key).toSet();
    expect(
      marked,
      containsAll(_expectedMarkedSites),
      reason: '正向清单里的调用点必须被扫到并且带着 wbiNoReplayExtra',
    );
  });

  test('wbi 写接口必须显式带 wbiNoReplayExtra（或命中白名单）', () {
    final unguarded = sites
        .where((s) => s.isWrite && s.wbiSigned && !s.noReplay)
        .where((s) => !_whitelist.containsKey(s.key))
        .toList();

    expect(
      unguarded,
      isEmpty,
      reason:
          'wbi 写接口在 -352 后会被自动重放 = 重复提交。'
          '给这些调用点加 `options: Options(extra: {Request.wbiNoReplayExtra: true})`，'
          '或在测试的白名单里写清「为什么重放无害」。未标者：\n'
          '${unguarded.join('\n')}',
    );
  });

  test('白名单不是永久豁免：每条都必须命中一个现存调用点', () {
    final keys = sites.map((s) => s.key).toSet();
    final stale = _whitelist.keys.where((k) => !keys.contains(k)).toList();

    expect(
      stale,
      isEmpty,
      reason: '白名单里的调用点已经不存在（改名 / 删除）：请删掉对应豁免。残留：$stale',
    );
  });

  test('带开关的调用点必须是 wbi 请求（开关不能乱贴）', () {
    final noise = sites.where((s) => s.noReplay && !s.wbiSigned).toList();

    expect(
      noise,
      isEmpty,
      reason:
          '`wbiNoReplayExtra` 只对带 w_rid 的请求有意义；'
          '贴在非 wbi 请求上说明标注放错了位置（会掩盖真正的写接口）。'
          '可疑调用点：$noise',
    );
  });
}
