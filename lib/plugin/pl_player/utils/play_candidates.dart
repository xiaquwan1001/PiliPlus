import 'package:piliplusplus/plugin/pl_player/models/data_source.dart';

/// playurl 备用地址（`backup_url`）的纯轮换逻辑。
///
/// 与播放器无关，便于离线单测
/// （见 `test/plugin/pl_player/play_candidates_test.dart`）。
abstract final class PlayCandidates {
  /// 用 [next] 替换 [source] 的视频地址，音频地址与备用列表保持不变。
  ///
  /// `PlPlayerController._rotateCandidate` 的唯一构造点：抽成纯函数是为了让
  /// 「轮换后仍带 `audioSource`/`backups`」可离线断言。
  static NetworkSource buildRotatedSource({
    required NetworkSource source,
    required String next,
  }) => NetworkSource(
    videoSource: next,
    audioSource: source.audioSource,
    backups: source.backups,
  );

  /// 返回 [candidates] 中排在 [current] 之后的下一个可用地址（到尾部循环）。
  ///
  /// - [current] 在列表里：取其后第一个非空且不等于 [current] 的地址；
  ///   到尾部环绕回开头。
  /// - [current] 不在列表里（例如主地址是 CDN 改写后的 URL）：取第一个
  ///   非空且不等于 [current] 的地址。
  /// - 没有可用候选（空列表 / 全部与 [current] 相同）返回 null。
  ///
  /// 纯函数：不读全局状态、不做 URL 去重之外的判断，调用方负责限次。
  static String? nextCandidate(String current, List<String> candidates) {
    final usable = candidates
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty && e != current)
        .toList(growable: false);
    if (usable.isEmpty) return null;
    final index = candidates.indexWhere((e) => e.trim() == current);
    if (index == -1) return usable.first;
    // 从 current 之后找下一个可用项（环绕一圈）。
    for (var step = 1; step <= candidates.length; step++) {
      final candidate = candidates[(index + step) % candidates.length].trim();
      if (candidate.isEmpty || candidate == current) continue;
      return candidate;
    }
    return null;
  }
}
