// B3-06 + B3-16（subtitle 侧）：字幕的缓存形状与 null 文案。
//
// 1. `toJson` 以前不写 `subtitle_url` / `is_ai`，`_fromLocal` 也不读：
//    `entry.json` 落盘即丢下载地址，`LocalSubtitle.subtitleUrl` 永远是 null，
//    而消费点 `download_service._downloadSubtitle` 原来用 `subtitleUrl!` 解包。
// 2. `lan_doc` 用 `'${json["lan_doc"]}'`：字段缺失时列表里直接显示字符串 "null"。

import 'dart:io';

import 'package:piliplusplus/models_new/download/bili_download_entry_info.dart';
import 'package:piliplusplus/models_new/video/video_play_info/subtitle.dart';
import 'package:piliplusplus/services/download/download_service.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';

BiliDownloadEntryInfo entry(String dir) =>
    BiliDownloadEntryInfo(
        isCompleted: false,
        totalBytes: 1,
        downloadedBytes: 0,
        title: 't',
        cover: '',
        preferedVideoQuality: 80,
        guessedTotalBytes: 1,
        totalTimeMilli: 1,
        danmakuCount: 0,
        avid: 1,
        bvid: 'BV1',
        pageData: PageInfo(cid: 1, page: 1, hasAlias: false, tid: 0),
      )
      ..pageDirPath = dir
      ..entryDirPath = dir;

void main() {
  group('fromJson（接口形状）', () {
    test('缺 lan_doc 时留 null，不拼成字符串 "null"', () {
      final sub = Subtitle.fromJson({'id': 1, 'lan': 'zh-CN', 'type': 0});

      expect(sub.lanDoc, isNull, reason: '旧写法这里是 "null"，会直接显示在字幕列表里');
      expect(sub.lan, 'zh-CN');
      expect(sub.isAi, isFalse);
    });

    test('AI 字幕：type == 1 时 lan_doc 追加「（AI）」且 isAi 为真', () {
      final sub = Subtitle.fromJson({
        'id': 2,
        'lan': 'ai-zh',
        'type': 1,
        'lan_doc': '中文',
        'subtitle_url': 'https://s/2.json',
      });

      expect(sub.isAi, isTrue);
      expect(sub.lanDoc, '中文（AI）');
      expect(sub.subtitleUrl, 'https://s/2.json');
    });

    test('缺 lan 不抛（late String 以前会炸）', () {
      final sub = Subtitle.fromJson({'id': 3});
      expect(sub.lan, '');
    });
  });

  group('缓存形状（entry.json）', () {
    test('toJson 写出 subtitle_url 与 is_ai，往返不丢', () {
      final sub = Subtitle(
        id: 2,
        lan: 'ai-zh',
        lanDoc: '中文（AI）',
        subtitleUrl: 'https://s/2.json',
        type: 1,
        isAi: true,
      );

      final json = sub.toJson();
      expect(json['subtitle_url'], 'https://s/2.json');
      expect(json['is_ai'], isTrue);

      final list = LocalSubtitle.fromCache([json], '/tmp/entry');
      expect(list, hasLength(1));
      final restored = list!.single;
      expect(
        restored.subtitleUrl,
        'https://s/2.json',
        reason: '旧 toJson 不写 subtitle_url ⇒ 落盘即丢，下载地址永远读不回来',
      );
      expect(restored.isAi, isTrue);
      expect(restored.lanDoc, '中文（AI）');
      expect(restored.path, endsWith('2.subtitle'));
    });

    test('旧缓存（没有 is_ai / subtitle_url）仍能读：isAi 按 type == 1 重建', () {
      final list = LocalSubtitle.fromCache([
        {'id': 1, 'lan': 'zh', 'type': 0, 'lan_doc': '中文'},
        {'id': 2, 'lan': 'ai-zh', 'type': 1, 'lan_doc': '中文'},
      ], '/tmp/entry');

      expect(list, hasLength(2));
      expect(list!.map((e) => e.isAi), [false, true]);
      expect(list.map((e) => e.subtitleUrl), [null, null]);
    });
  });

  group('消费点（download_service._downloadSubtitle）', () {
    test('subtitleUrl 为 null：跳过并返回 false，且不把 NullError 当异常吞掉', () async {
      final printed = <String>[];
      final original = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) printed.add(message);
      };
      addTearDown(() => debugPrint = original);

      final tmp = Directory.systemTemp.createTempSync('subtitle_null_url_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final service = DownloadService();
      final ok = await service.downloadSubtitleForTest(
        entry(tmp.path),
        Subtitle(id: 1, lan: 'zh', lanDoc: '中文'),
      );

      expect(ok, isFalse, reason: '没有地址就是没下载成');
      expect(
        printed.join('\n'),
        isNot(contains('Null check operator')),
        reason:
            '以前 subtitleUrl! 抛的 NullError 被 catch 静默吞掉（只留一行 debugPrint），'
            '「没地址」被伪装成「下载失败」',
      );
      expect(
        File('${tmp.path}/subtitles/1.subtitle').existsSync(),
        isFalse,
        reason: '没有地址不该凭空造一个空字幕文件',
      );
    });
  });
}
