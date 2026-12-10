// 下载产物（视频分片 / 弹幕缓存）的续传与可读性策略。
//
// 抽成纯函数以便单测：DownloadManager 用它决定如何写本地分片，
// DownloadService / PlDanmakuController 用它判断弹幕缓存是否还能读。

enum ResumeDecision {
  /// 服务端返回的是 Range 剩余分片（或本地为空），追加写入。
  append,

  /// 服务端忽略了 Range，body 是完整文件；本地旧数据必须截断后重写。
  truncateAndWrite,

  /// 416 且本地长度已等于服务端总长，无需再写流。
  complete,

  /// 响应无法用于续传（状态码/长度不符），删除本地文件重下。
  fail,
}

final _contentRangeTotal = RegExp(r'^bytes\s+\*/(\d+)$');

/// 根据续传响应判断本地分片该如何写入。
///
/// - `received == 0`：本地为空，200/206 都从头写（此时 append 等价于覆盖）。
/// - `received > 0 && 206`：服务端遵守了 Range，追加剩余分片。
/// - `received > 0 && 200`：服务端忽略了 Range，直接追加会拼出坏文件，必须截断重写。
/// - `416`：只认 `Content-Range: bytes */N` 且 N 等于本地长度才说明本地已完整；
///   缺失/非法时失败。416 响应体自身的 Content-Length 与文件总长无关，
///   `contentLength` 参数不参与该判定。
/// - 其他状态码：失败。
ResumeDecision decideResume({
  required int statusCode,
  required int received,
  required int? contentLength,
  required String? contentRange,
}) {
  if (received == 0) {
    return statusCode == 200 || statusCode == 206
        ? ResumeDecision.append
        : ResumeDecision.fail;
  }
  if (statusCode == 206) {
    return ResumeDecision.append;
  }
  if (statusCode == 200) {
    return ResumeDecision.truncateAndWrite;
  }
  if (statusCode == 416) {
    // 只认 `Content-Range: bytes */N` 且 N == 本地长度；416 响应体自身的
    // Content-Length 是错误体的长度，不能当作文件总长，否则本地半截文件恰好
    // 等于错误体长度时会把坏文件静默标成完成。
    final match = contentRange == null
        ? null
        : _contentRangeTotal.firstMatch(contentRange.trim());
    final total = match == null ? null : int.tryParse(match.group(1)!);
    return total == received ? ResumeDecision.complete : ResumeDecision.fail;
  }
  return ResumeDecision.fail;
}

/// 可信弹幕缓存的最短字节数：更短的文件必然是被截断/损坏的半成品。
/// 正常 DmSegMobileReply 即使只有一条弹幕也远超此值，0 字节文件不再被当作“已缓存”。
const int minDanmakuCacheBytes = 8;

bool isDanmakuCacheUsable(int length) => length >= minDanmakuCacheBytes;
