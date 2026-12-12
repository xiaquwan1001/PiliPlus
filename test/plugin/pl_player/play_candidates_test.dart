import 'package:piliplusplus/plugin/pl_player/models/data_source.dart';
import 'package:piliplusplus/plugin/pl_player/utils/play_candidates.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const primary = 'https://upos-sz-mirrorcosov.bilivideo.com/a.m4s?os=cosovbv';
  const backup1 = 'https://upos-hz-mirrorakam.akamaized.net/a.m4s?hdnts=x';
  const backup2 = 'https://cn-hbxy-cu-01.bilivideo.com/a.m4s?hdnts=y';

  group('nextCandidate', () {
    test('取主地址之后的下一个候选', () {
      expect(
        PlayCandidates.nextCandidate(primary, [primary, backup1, backup2]),
        backup1,
      );
    });

    test('已用第一个候选时继续往后', () {
      expect(
        PlayCandidates.nextCandidate(backup1, [primary, backup1, backup2]),
        backup2,
      );
    });

    test('到尾部环绕回开头（跳过 current 自身）', () {
      expect(
        PlayCandidates.nextCandidate(backup2, [primary, backup1, backup2]),
        primary,
      );
    });

    test('current 不在候选列表里 ⇒ 取第一个候选', () {
      // CDN 选择会改写 host，改写后的 URL 与 playurl 返回的原文不同。
      expect(
        PlayCandidates.nextCandidate(
          'https://upos-sz-mirrorali.bilivideo.com/a.m4s?os=cosovbv',
          [backup1, backup2],
        ),
        backup1,
      );
    });

    test('空列表 / 全部与 current 相同 ⇒ null（不能原地打转）', () {
      expect(PlayCandidates.nextCandidate(primary, const []), isNull);
      expect(
        PlayCandidates.nextCandidate(primary, [primary, primary]),
        isNull,
      );
      expect(
        PlayCandidates.nextCandidate(primary, ['   ', '']),
        isNull,
      );
    });

    test('候选里的空串/空白被跳过', () {
      expect(
        PlayCandidates.nextCandidate(primary, [primary, '', '  ', backup2]),
        backup2,
      );
    });
  });

  group('buildRotatedSource（_rotateCandidate 的唯一构造点）', () {
    const audio = 'https://upos-sz-mirrorcosov.bilivideo.com/a.m4s?audio=1';

    test('轮换只换视频地址，音频与备用列表原样保留', () {
      final source = NetworkSource(
        videoSource: primary,
        audioSource: audio,
        backups: const [primary, backup1, backup2],
      );
      final rotated = PlayCandidates.buildRotatedSource(
        source: source,
        next: backup1,
      );
      expect(rotated.videoSource, backup1);
      expect(rotated.audioSource, audio);
      expect(rotated.backups, [primary, backup1, backup2]);
    });

    test('nextCandidate → buildRotatedSource 的接线：真 source 推出下一个地址', () {
      final source = NetworkSource(
        videoSource: primary,
        audioSource: audio,
        backups: const [primary, backup1, backup2],
      );
      final next = PlayCandidates.nextCandidate(
        source.videoSource,
        source.backups,
      );
      expect(next, isNotNull);
      final rotated = PlayCandidates.buildRotatedSource(
        source: source,
        next: next!,
      );
      // 阴性对照：buildRotatedSource 若退化成沿用 source.videoSource，这里必红。
      expect(rotated.videoSource, backup1);
      expect(rotated.videoSource, isNot(source.videoSource));
      expect(rotated.backups, source.backups);
    });

    test('没有可用候选时不会轮换（原 source 保持不变）', () {
      final source = NetworkSource(
        videoSource: primary,
        audioSource: null,
        backups: const [primary],
      );
      final next = PlayCandidates.nextCandidate(
        source.videoSource,
        source.backups,
      );
      expect(next, isNull);
    });
  });
}
