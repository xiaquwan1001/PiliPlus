import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/user.dart';
import 'package:PiliPlus/models_new/history/data.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

import 'scripted_adapter.dart';

void main() {
  late Directory tempDir;
  late Box<dynamic> setting;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-l-http-cursor-');
    Hive.init(tempDir.path);
    setting = await Hive.openBox<dynamic>('setting');
    GStorage.setting = setting;
    await setting.put(SettingBoxKey.retryCount, 0);
    await setting.put(SettingBoxKey.enableHttp2, false);
    Request(); // 触发 dio 单例构造
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  group('HistoryCursor.fromJson 容错', () {
    test('正常 cursor 解析出 max / view_at / business', () {
      final c = HistoryCursor.fromJson({
        'max': 1700000000,
        'view_at': 1699999999,
        'business': 'archive',
      });
      expect(c.max, 1700000000);
      expect(c.viewAt, 1699999999);
      expect(c.business, 'archive');
    });

    test('缺失 / null / 类型不符都不得抛，字段为 null', () {
      expect(HistoryCursor.fromJson(null).max, isNull);
      expect(HistoryCursor.fromJson('garbage').viewAt, isNull);
      expect(HistoryCursor.fromJson({'max': 'not-an-int'}).max, isNull);
      expect(HistoryCursor.fromJson({'view_at': null}).viewAt, isNull);
      final data = HistoryData.fromJson({
        'list': [],
        'cursor': {'max': true},
      });
      expect(data.cursor, isNotNull);
      expect(data.cursor!.max, isNull);
    });

    test('HistoryData 无 cursor 字段时 cursor 为 null（回退路径前提）', () {
      expect(HistoryData.fromJson({'list': []}).cursor, isNull);
    });
  });

  group('historyList 入参 cursor 优先 / 回退', () {
    final recorded = <Map<String, dynamic>>[];
    ScriptedAdapter install() {
      final adapter = ScriptedAdapter((options, call) {
        // dio 拦截器会先发 finger/spi 等旁路请求，只记录 history 本体。
        if (options.uri.path.contains('/history')) {
          recorded.add(Map<String, dynamic>.from(options.queryParameters));
        }
        return jsonBody({
          'code': 0,
          'data': {'list': []},
        }, 200);
      });
      Request.dio.httpClientAdapter = adapter;
      return adapter;
    }

    setUp(recorded.clear);

    test('带 cursor 时请求参数以 cursor 为准', () async {
      install();
      await UserHttp.historyList(
        type: 'all',
        max: 111,
        viewAt: 222,
        cursor: HistoryCursor()
          ..max = 333
          ..viewAt = 444,
      );
      expect(recorded.single['max'], 333);
      expect(recorded.single['view_at'], 444);
    });

    test('cursor 缺字段 / 缺失时回退 max / view_at', () async {
      install();
      await UserHttp.historyList(
        type: 'all',
        max: 111,
        viewAt: 222,
        cursor: HistoryCursor(),
      );
      expect(recorded[0]['max'], 111, reason: 'cursor 空 max 应回退入参 max');
      expect(recorded[0]['view_at'], 222);

      await UserHttp.historyList(type: 'all', max: 555, viewAt: 666);
      expect(recorded[1]['max'], 555, reason: '无 cursor 走旧路径');
      expect(recorded[1]['view_at'], 666);
    });

    test('无 cursor 无 max/view_at 时参数为 0（旧行为不变）', () async {
      install();
      await UserHttp.historyList(type: 'all');
      expect(recorded.single['max'], 0);
      expect(recorded.single['view_at'], 0);
    });
  });

  group('翻页判据：cursor 未前进即停', () {
    // 与 HistoryController.customHandleResponse 同判据：非刷新页 cursor
    // 与上一页相同（max/viewAt 均不变）⇒ isEnd。
    bool shouldStop({required bool isRefresh, required List<HistoryCursor> seen}) {
      final cursor = seen.last;
      if (cursor.isEmpty) return false;
      if (!isRefresh && cursor.notAdvancedFrom(seen.length >= 2 ? seen[seen.length - 2] : null)) {
        return true;
      }
      return false;
    }

    test('cursor 前进时继续翻页', () {
      final seen = [
        HistoryCursor()
          ..max = 1
          ..viewAt = 10,
        HistoryCursor()
          ..max = 2
          ..viewAt = 20,
      ];
      expect(shouldStop(isRefresh: false, seen: seen), isFalse);
    });

    test('cursor 重复即止', () {
      final seen = [
        HistoryCursor()
          ..max = 2
          ..viewAt = 20,
        HistoryCursor()
          ..max = 2
          ..viewAt = 20,
      ];
      expect(shouldStop(isRefresh: false, seen: seen), isTrue);
    });

    test('刷新页永不因 cursor 重复判停', () {
      final seen = [
        HistoryCursor()
          ..max = 2
          ..viewAt = 20,
        HistoryCursor()
          ..max = 2
          ..viewAt = 20,
      ];
      expect(shouldStop(isRefresh: true, seen: seen), isFalse);
    });

    test('cursor 缺失时不判停（回退旧 max/viewAt 路径）', () {
      final seen = [HistoryCursor()];
      expect(shouldStop(isRefresh: false, seen: seen), isFalse);
    });
  });
}
