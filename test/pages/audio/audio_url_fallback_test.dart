import 'dart:io';

import 'package:piliplusplus/grpc/bilibili/app/listener/v1.pb.dart'
    show DashItem, PlayDASH, PlayInfo, PlayURL, PlayURLResp, ResponseUrl;
import 'package:piliplusplus/pages/audio/controller.dart'
    show isStaleResponse, pickAudioPlayUrls;
import 'package:fixnum/fixnum.dart' show Int64;
import 'package:flutter_test/flutter_test.dart';

/// F1-11 / F1-12 / F1-13：音频页代际、无音源空返回、报错去重闸门。
///
/// 三条都抽成纯函数/源码接线断言，不起真播放器、不碰 Pref。
/// `pickAudioPlayUrls` 只挑地址列表，`VideoUtils.getCdnUrl`（读 Pref）留在
/// 调用方。
void main() {
  PlayURLResp resp(PlayInfo? info) => info == null
      ? PlayURLResp()
      : PlayURLResp(playerInfo: {Int64(1): info}.entries);

  group('F1-12 PlayURLResp → 音源地址列表', () {
    test('dash：返回选中音质的 baseUrl + backupUrl', () {
      final data = resp(
        PlayInfo(
          playDash: PlayDASH(
            audio: [
              DashItem(
                id: 30280,
                baseUrl: 'https://base-a',
                backupUrl: ['https://backup-a'],
              ),
            ],
          ),
        ),
      );
      expect(pickAudioPlayUrls(data, cacheAudioQa: 30216), [
        'https://base-a',
        'https://backup-a',
      ]);
    });

    test('dash 音轨为空 ⇒ null（旧实现裸 return 后被当成功）', () {
      final data = resp(PlayInfo(playDash: PlayDASH(audio: [])));
      expect(pickAudioPlayUrls(data, cacheAudioQa: 30216), isNull);
    });

    test('durl：返回第一段的地址', () {
      final data = resp(
        PlayInfo(
          playUrl: PlayURL(
            durl: [
              ResponseUrl(url: 'https://durl-a', backupUrl: ['https://durl-b']),
            ],
          ),
        ),
      );
      expect(pickAudioPlayUrls(data, cacheAudioQa: 30216), [
        'https://durl-a',
        'https://durl-b',
      ]);
    });

    test('durl 为空 / 没有 playerInfo / 既无 dash 也无 durl ⇒ null', () {
      expect(
        pickAudioPlayUrls(
          resp(PlayInfo(playUrl: PlayURL(durl: []))),
          cacheAudioQa: 30216,
        ),
        isNull,
      );
      expect(pickAudioPlayUrls(PlayURLResp(), cacheAudioQa: 30216), isNull);
      expect(
        pickAudioPlayUrls(resp(PlayInfo(qn: 1)), cacheAudioQa: 30216),
        isNull,
      );
    });

    test('_queryPlayUrl 把空返回当失败（不换标题/封面，有提示）', () {
      final source = File('lib/pages/audio/controller.dart').readAsStringSync();
      expect(source, contains('if (!_onPlay(response))'));
      expect(source, contains('该音频暂无可用音源'));
      expect(source, contains('pickAudioPlayUrls(data, cacheAudioQa: cacheAudioQa)'));
    });
  });

  group('F1-11 音源代际', () {
    test('isStaleResponse：同代际可用，换代即作废', () {
      expect(isStaleResponse(0, 0), isFalse);
      expect(isStaleResponse(1, 2), isTrue);
      expect(isStaleResponse(2, 1), isTrue);
    });

    test('playIndex/切 P 换代，响应落地前检查代际', () {
      final source = File('lib/pages/audio/controller.dart').readAsStringSync();
      final playIndex = source.indexOf('void playIndex(');
      expect(playIndex, isNonNegative);
      expect(
        source.substring(playIndex, source.indexOf('getFavRidType', playIndex)),
        contains('_beginPlayGeneration()'),
      );
      expect(source, contains('isStaleResponse(generation, _playGen)'));
      expect(source, contains('_playGen++'));

      final query = source.indexOf('Future<bool> _queryPlayUrl()');
      final onPlayAt = source.indexOf('_onPlay(response)', query);
      final staleAt = source.indexOf('isStaleResponse(generation, _playGen)', query);
      expect(query, isNonNegative);
      expect(staleAt, greaterThan(query));
      expect(onPlayAt, greaterThan(staleAt), reason: '代际检查必须在落地之前');
    });
  });

  group('F1-13 ErrorReportGate 接线', () {
    test('codec 每媒体只说一次，other 走时间窗去重', () {
      final source = File('lib/pages/audio/controller.dart').readAsStringSync();
      expect(source, contains('_errorGate = ErrorReportGate()'));
      expect(source, contains("_errorGate.oncePerMedia('hintCodec')"));
      expect(source, contains("_errorGate.shouldReport('event:\$event')"));
      expect(source, contains('_errorGate.resetForNewMedia()'));
      expect(
        source,
        isNot(contains("case PlayerErrorKind.codec:\n        SmartDialog.showToast")),
        reason: 'codec 提示必须被闸门包住',
      );
    });
  });
}
