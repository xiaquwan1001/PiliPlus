import 'package:piliplusplus/models/common/video/base_quality.dart';
import 'package:piliplusplus/models/common/video/cdn_type.dart';
import 'package:piliplusplus/models/common/video/video_decode_type.dart';
import 'package:piliplusplus/models/video/play/url.dart'
    show AudioItem, VideoItem, FormatItem;
import 'package:piliplusplus/models_new/live/live_room_play_info/codec.dart';
import 'package:piliplusplus/utils/extension/iterable_ext.dart';
import 'package:piliplusplus/utils/storage_pref.dart';
import 'package:flutter/foundation.dart' show kDebugMode, debugPrint;

abstract final class VideoUtils {
  static CDNService cdnService = Pref.defaultCDNService;
  static String? liveCdnUrl = Pref.liveCdnUrl;
  static bool disableAudioCDN = Pref.disableAudioCDN;

  static const _proxyTf = 'proxy-tf-all-ws.bilivideo.com';

  static final _mirrorRegex = RegExp(
    r'^https?://(?:upos-\w+-(?!302)\w+|(?:upos|proxy)-tf-[^/]+)\.(?:bilivideo|akamaized)\.(?:com|net)/upgcxcode',
  );

  static final _mCdnTfRegex = RegExp(
    r'^https?://(?:(?:(?:\d{1,3}\.){3}\d{1,3}|[^/]+\.mcdn\.bilivideo\.(?:com|cn|net))(?:\:\d{1,5})?/v\d/resource)',
  );

  static String getCdnUrl(
    Iterable<String> urls, {
    CDNService? defaultCDNService,
    bool isAudio = false,
  }) {
    defaultCDNService ??= cdnService;

    if (defaultCDNService == CDNService.baseUrl) {
      return urls.first;
    }

    if (defaultCDNService == CDNService.akamai &&
        !(isAudio && disableAudioCDN)) {
      // Akamai URLs have their own signature (e.g. hdnts). Replacing another
      // CDN's host preserves the wrong signature and results in HTTP 403.
      // Keep the API-provided URL intact, including its encoded query string.
      return urls.firstWhere(
        (url) => Uri.tryParse(url)?.host == CDNService.akamai.host,
        orElse: () => urls.first,
      );
    }

    String? mcdnTf;
    String? mcdnUpgcxcode;

    String last = '';
    for (final url in urls) {
      last = url;
      if (_mirrorRegex.hasMatch(url)) {
        final uri = Uri.parse(url);
        if (uri.queryParameters['os'] == 'mcdn') {
          // upos-sz-mirrorcoso1.bilivideo.com os=mcdn
          mcdnUpgcxcode = url;
        } else {
          if (defaultCDNService == CDNService.backupUrl ||
              (isAudio && disableAudioCDN)) {
            return url;
          }
          return uri.replace(host: defaultCDNService.host).toString();
        }
      }

      if (_mCdnTfRegex.hasMatch(url)) {
        mcdnTf = url;
        continue;
      }

      // upos-\w*-302.* & bcache & mcdn host but upgcxcode path
      if (url.contains('/upgcxcode/')) {
        mcdnUpgcxcode = url;
        continue;
      }

      // may be deprecated
      if (url.contains('szbdyd.com')) {
        final uri = Uri.parse(url);
        final hostname =
            uri.queryParameters['xy_usource'] ?? defaultCDNService.host;
        return uri
            .replace(scheme: 'https', host: hostname, port: 443)
            .toString();
      }

      if (kDebugMode) {
        debugPrint('unknown cdn type: $url');
      }
    }

    return mcdnUpgcxcode == null
        ? mcdnTf == null
              ? last
              : Uri(
                  scheme: 'https',
                  host: _proxyTf,
                  queryParameters: {'url': mcdnTf},
                ).toString()
        : Uri.parse(mcdnUpgcxcode)
              .replace(host: defaultCDNService.host ?? CDNService.ali.host)
              .toString();
  }

  static String getLiveCdnUrl(CodecItem e, {int index = 0}) {
    final urlInfo = e.urlInfo.getOrFirst(index);
    return (liveCdnUrl ?? urlInfo.host) + e.baseUrl + urlInfo.extra;
  }

  static VideoDecodeFormatType selectCodec(
    Iterable<String> codecs,
    List<VideoDecodeFormatType> preferCodecs,
  ) {
    if (preferCodecs.isNotEmpty) {
      int bestIndex = preferCodecs.length;
      for (final e in codecs) {
        for (int i = 0; i < bestIndex; i++) {
          if (preferCodecs[i].codes.any(e.startsWith)) {
            bestIndex = i;
            if (bestIndex == 0) {
              return preferCodecs[0];
            }
            break;
          }
        }
      }
      if (bestIndex < preferCodecs.length) {
        return preferCodecs[bestIndex];
      }
    }
    return VideoDecodeFormatType.fromString(codecs.first);
  }

  static int _findAvailableVideoQuality(
    List<VideoItem> videoList,
    List<int>? acceptQuality,
    int preferQuality,
  ) {
    final highestVideoQa = videoList.first.id;
    if (preferQuality >= highestVideoQa) {
      return highestVideoQa;
    }

    if (acceptQuality != null && acceptQuality.isNotEmpty) {
      return acceptQuality.findTargetMedia((e) => e, preferQuality);
    }

    return videoList.findTargetMedia((e) => e.id, preferQuality).quality.code;
  }

  static (
    int targetQuality,
    FormatItem targetFormat,
    VideoDecodeFormatType targetDecode,
    VideoItem targetVideo,
  )
  findTargetVideo(
    List<VideoItem> videoList,
    int preferQuality,
    List<int>? acceptQuality,
    List<FormatItem> supportFormats,
    List<VideoDecodeFormatType> preferCodecs,
  ) {
    assert(videoList.isNotEmpty);

    final targetQuality = _findAvailableVideoQuality(
      videoList,
      acceptQuality,
      preferQuality,
    );

    final targetFormat = supportFormats.firstWhere(
      (e) => e.quality == targetQuality,
      orElse: () => supportFormats.first,
    );

    final targetDecode = VideoUtils.selectCodec(
      targetFormat.codecs!,
      preferCodecs,
    );

    final targetQaVideoList = videoList
        .where((e) => e.id == targetQuality)
        .toList();

    final targetVideo = targetQaVideoList.firstWhere(
      (e) => targetDecode.codes.any(e.codecs!.startsWith),
      orElse: () => targetQaVideoList.first,
    );

    return (targetVideo.id, targetFormat, targetDecode, targetVideo);
  }

  /// 把「设置代理」里的 host 归一化成不带 scheme/路径的主机名。
  ///
  /// 设置页的 host 输入框没有格式约束：用户填 `http://1.2.3.4`、
  /// `https://1.2.3.4/`、`1.2.3.4:7890` 都是常见写法。直接拼成
  /// `http://http://1.2.3.4:7890` 会让 mpv 完全打不开 stream。
  ///
  /// 返回 null 表示无法归一化（空串、含路径/端口/空白/协议之外的 scheme）。
  static String? normalizeProxyHost(String raw) {
    var host = raw.trim();
    final scheme = RegExp(r'^([a-zA-Z][a-zA-Z0-9+.-]*)://').firstMatch(host);
    if (scheme != null) {
      final name = scheme.group(1)!.toLowerCase();
      // socks5/http/https 只在 dart 侧 dio 有意义，mpv 的 --http-proxy 只吃
      // http 代理；这里只剥离，不改变 mpv 侧的协议（始终 http://）。
      if (name != 'http' && name != 'https') return null;
      host = host.substring(scheme.end);
    }
    // 去掉误贴进来的路径 / 结尾斜杠
    final slash = host.indexOf('/');
    if (slash != -1) host = host.substring(0, slash);
    host = host.trim();
    if (host.isEmpty) return null;
    // 端口必须填在「端口」输入框：host 里残留 `:` 说明用户把 port 粘进来了，
    // 拼出来会是 `http://1.2.3.4:7890:7890`，宁可退回直连也不下发非法值。
    if (host.contains(':')) return null;
    // 空白 / 反斜杠 / 其它 url 分隔符都视为非法
    if (RegExp(r'[\s\\?#@]').hasMatch(host)) return null;
    return host;
  }

  /// mpv 侧的 `--http-proxy`：让抓流也走「设置代理」里的 host:port。
  ///
  /// 此前只有 dart 侧请求（api/danmaku/图片）走系统代理，mpv 直连 CDN；
  /// 代理是唯一出网路径时（如校园网封 `*.bilivideo.com`）播放会一直转圈。
  /// 未开启代理、host 无法归一化或端口非法时返回空 map（保持直连）。
  ///
  /// 该选项只在 `Player.create` 时生效，改设置后需要重建 Player 才生效
  /// （调用点的提示逻辑见 `PlPlayerController._warnProxyChanged`）。
  static Map<String, String> mpvProxyOptions() {
    if (!Pref.enableSystemProxy) return const {};
    final host = normalizeProxyHost(Pref.systemProxyHost);
    final port = int.tryParse(Pref.systemProxyPort.trim());
    if (host == null || port == null || port <= 0 || port > 65535) {
      return const {};
    }
    return {'http-proxy': 'http://$host:$port'};
  }

  static AudioItem findTargetAudio(
    List<AudioItem> audioList,
    int preferQuality,
  ) {
    assert(audioList.isNotEmpty);

    final preferredRank = AudioQuality.fromCode(preferQuality).rank;
    return audioList.findTargetMedia(
      (audio) => AudioQuality.fromCode(audio.id).rank,
      preferredRank,
    );
  }
}
