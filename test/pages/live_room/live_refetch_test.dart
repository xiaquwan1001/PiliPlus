import 'dart:io';

import 'package:piliplusplus/models/common/video/base_quality.dart';
import 'package:piliplusplus/models_new/live/live_room_play_info/codec.dart';
import 'package:piliplusplus/models_new/live/live_room_play_info/url_info.dart';
import 'package:piliplusplus/pages/live_room/controller.dart';
import 'package:piliplusplus/plugin/pl_player/models/data_source.dart';
import 'package:piliplusplus/plugin/pl_player/utils/player_error_policy.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:piliplusplus/utils/video_utils.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// F1-01：直播没有「重新取流」路径。
///
/// `recoveryPathFor` 曾对 `isLive` 恒走 `reopenCurrent`，而直播地址
/// （`UrlInfo.extra` 就是带签名的 query）会过期——主播重开播 / CDN 换签 /
/// 该 host 对本地区 403 之后，「重连」永远重开同一个死地址，直播间只能
/// 退出重进。修法：直播间把自己「重新 queryLiveUrl + setDataSource」的回调
/// 注入共享单例播放器，选路改成「有回调即重取」。
///
/// 这里两件事分开钉：
/// 1. 生产纯函数 [recoveryPathFor] 的选路 + 假回调真的被调用（无回调时仍
///    退回 `reopenCurrent`）；
/// 2. 直播间**真的**把这个回调装到 `plPlayerController` 上、`onClose` 复原
///    ——控制器需要真实路由才能构造（`roomId = Get.arguments`），只能源码
///    断言，与 `test/plugin/pl_player/live_source_flag_test.dart` 同一手法。
///
/// 阴性对照见 LANE-L.md：把 `recoveryPathFor` 改回
/// `isLive || !hasRefetchDataSource ? ...`、把注入那两行删掉、
/// 或让 `_liveSource()` 不传 `backups`，下面的用例都会红。
void main() {
  final source = File(
    'lib/pages/live_room/controller.dart',
  ).readAsStringSync();

  String slice(String from, {String? to}) {
    final start = source.indexOf(from);
    expect(start, isNonNegative, reason: 'live_room/controller.dart 里找不到 `$from`');
    if (to == null) return source.substring(start);
    final end = source.indexOf(to, start + from.length);
    expect(end, greaterThan(start), reason: '`$from` 之后找不到 `$to`');
    return source.substring(start, end);
  }

  var hiveDir = '';

  setUpAll(() async {
    // `VideoUtils.liveCdnUrl` / 控制器的 `Pref` 字段初始化要读 Hive 设置箱。
    final dir = await Directory.systemTemp.createTemp('piliplus-live-refetch-');
    hiveDir = dir.path;
    Hive.init(hiveDir);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.video = await Hive.openBox('video');
    GStorage.localCache = await Hive.openBox('localCache');
  });

  tearDownAll(() async {
    await Hive.close();
    await Directory(hiveDir).delete(recursive: true);
  });

  group('直播恢复选路：有回调即重取（旧实现恒重开同一失效地址）', () {
    /// `refetchAndPlay` 的分发只有两条分支：按 [recoveryPathFor] 选路，
    /// refetch 分支调页面回调、reopenCurrent 分支不调。判定本身来自生产
    /// 代码，这里只复现这两行分发，用来观察「回调有没有被调用」。
    Future<DataSource?> drive(
      RecoveryPath path,
      Future<DataSource> Function()? refetch,
    ) async => path == RecoveryPath.refetchFromPage ? refetch!() : null;

    test('直播带自己注入的回调 ⇒ refetchFromPage，且回调被调用（重新取流）', () async {
      expect(
        recoveryPathFor(isLive: true, hasRefetchDataSource: true),
        RecoveryPath.refetchFromPage,
      );

      var calls = 0;
      var expires = 1;
      // 假回调：模拟直播间「重新 queryLiveUrl + setDataSource」——每调一次
      // 换一个新签名（旧地址 expires=1 就是那个会过期的死链接）。
      Future<DataSource> refetch() async {
        calls += 1;
        expires += 1;
        return NetworkSource(
          videoSource: 'https://live.example.com/live-bvc/room.m3u8?expires=$expires',
          audioSource: null,
        );
      }

      final result = await drive(
        recoveryPathFor(isLive: true, hasRefetchDataSource: true),
        refetch,
      );

      expect(calls, 1, reason: '直播恢复必须真的重新取流，而不是重开旧地址');
      expect(result!.videoSource, contains('expires=2'));
      expect(result.videoSource, isNot(contains('expires=1')));
    });

    test('直播没有回调时仍退回重开当前地址（reopenCurrent）', () async {
      expect(
        recoveryPathFor(isLive: true, hasRefetchDataSource: false),
        RecoveryPath.reopenCurrent,
      );
      final result = await drive(
        recoveryPathFor(isLive: true, hasRefetchDataSource: false),
        null,
      );
      expect(result, isNull, reason: '没有回调就不该有任何页面重取被触发');
    });
  });

  group('直播间接线：注入 / 复原重取回调', () {
    test('构造时就装上本房间的回调（早于 onInit 的第一次取流）', () {
      final ctor = slice(
        'LiveRoomController(this.heroTag) {',
        to: '  final String heroTag;',
      );
      final save = ctor.indexOf(
        '_prevRefetchDataSource = plPlayerController.refetchDataSource;',
      );
      final install = ctor.indexOf(
        'plPlayerController.refetchDataSource = _refetchLiveSource;',
      );
      expect(save, isNonNegative, reason: '进入直播间前必须记下原回调以便复原');
      expect(install, isNonNegative, reason: '直播间必须注入自己的重取回调');
      expect(
        save,
        lessThan(install),
        reason: '先存原回调再覆盖，否则 onClose 无从复原',
      );
      expect(
        source.indexOf('LiveRoomController(this.heroTag) {'),
        lessThan(source.indexOf('void onInit()')),
        reason: '注入必须早于 onInit 的 queryLiveUrl（视频页回调不能有窗口期）',
      );
    });

    test('回调内容就是「重新 queryLiveUrl + setDataSource」', () {
      final refetch = slice(
        'Future<DataSource> _refetchLiveSource()',
        to: 'Future<bool> queryLiveUrl(',
      );
      // 只刷新地址：重开由 refetchAndPlay 的 _applyDataSource 做，否则同一
      // 地址会被连开两次（视频页 queryVideoUrl(initPlayer: false) 同一约定）。
      expect(refetch, contains('await queryLiveUrl(initPlayer: false)'));
      expect(refetch, contains('_liveSource()'));
      expect(
        refetch,
        contains("throw StateError('直播间已退出或未取到播放地址')"),
        reason: '页面已关闭时不得把单例播放器开成本房间的流',
      );
      final initLiveUrl = slice(
        'Future<void>? initLiveUrl(',
        to: 'Future<void> queryLiveInfoH5(',
      );
      expect(
        initLiveUrl,
        contains('return initPlayer ? playerInit()?.whenComplete(_startSizeSub) : null;'),
        reason: 'initPlayer: false 必须真的跳过 setDataSource',
      );
    });

    test('onClose 复原：只还原自己装的回调（不留闭包、不剥视频页回调）', () {
      final close = slice('void onClose() {', to: 'super.onClose();');
      expect(
        close,
        contains(
          'if (plPlayerController.refetchDataSource == _refetchLiveSource)',
        ),
        reason: '别把后来者（另一个页面）装的回调覆盖掉',
      );
      expect(
        close,
        contains('plPlayerController.refetchDataSource = _prevRefetchDataSource;'),
      );
      // 单例复位（Batch2 REVIEW-PN P1-1）不能因为这次改动丢掉。
      expect(close, contains('plPlayerController.resetToVodSource();'));
    });
  });

  group('F1-02：备用 CDN 进 NetworkSource(backups:)', () {
    CodecItem codecWith(List<UrlInfo> urlInfo) => CodecItem(
      codecName: 'avc',
      currentQn: LiveQuality.superHD,
      acceptQn: const [LiveQuality.superHD],
      baseUrl: '/live-bvc/room.m3u8',
      urlInfo: urlInfo,
    );

    test('url_info 里其余 host 全部成为备用地址（按原顺序）', () {
      final codec = codecWith([
        UrlInfo(host: 'https://a.example.com', extra: '?expires=1&sig=a'),
        UrlInfo(host: 'https://b.example.com', extra: '?expires=1&sig=b'),
        UrlInfo(host: 'https://c.example.com', extra: '?expires=1&sig=c'),
      ]);
      final primary = VideoUtils.getLiveCdnUrl(codec, index: 1);
      expect(
        primary,
        'https://b.example.com/live-bvc/room.m3u8?expires=1&sig=b',
      );
      expect(liveBackupUrls(codec, primary, 1), [
        'https://a.example.com/live-bvc/room.m3u8?expires=1&sig=a',
        'https://c.example.com/live-bvc/room.m3u8?expires=1&sig=c',
      ]);
    });

    test('只有单 host 时为空（不编造地址，也不重复主地址）', () {
      final codec = codecWith([
        UrlInfo(host: 'https://a.example.com', extra: '?expires=1&sig=a'),
      ]);
      final primary = VideoUtils.getLiveCdnUrl(codec);
      expect(liveBackupUrls(codec, primary, 0), isEmpty);
    });

    test('主地址同时落到 playerInit 用的 NetworkSource 上', () {
      final build = slice(
        'NetworkSource? _liveSource()',
        to: 'Future<void>? playerInit(',
      );
      expect(build, contains('backups: _liveBackups'));
      final init = slice(
        'Future<void>? initLiveUrl(',
        to: 'Future<void> queryLiveInfoH5(',
      );
      expect(init, contains('_liveBackups = liveBackupUrls('));
    });
  });
}
