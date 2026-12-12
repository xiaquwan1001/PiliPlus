import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/http/error_msg.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/search/search_type.dart';
import 'package:PiliPlus/models/search/result.dart';
import 'package:PiliPlus/models/search/suggest.dart';
import 'package:PiliPlus/models_new/dynamic/dyn_topic_pub_search/data.dart';
import 'package:PiliPlus/models_new/pagelist/page_item.dart';
import 'package:PiliPlus/models_new/pgc/pgc_info_model/result.dart';
import 'package:PiliPlus/models_new/search/search_rcmd/data.dart';
import 'package:PiliPlus/models_new/search/search_trending/data.dart';
import 'package:PiliPlus/utils/extension/iterable_ext.dart';
import 'package:PiliPlus/utils/wbi_sign.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kDebugMode, visibleForTesting;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

/// `topicPubSearch` 的翻页参数（B4-10）。
///
/// 首页给 `page_size` + `page_num=1`，后续页只给 `offset`。`offset` 原先是
/// 硬编码的 `20 * (pageNum - 1)`，隐含「每页 20 条、中间没有任何过滤」；
/// 抽成纯函数后页大小可调，首页/后续页语义不变，且不需要联网就能钉住。
Map<String, Object> topicPubSearchPaging({
  required int pageNum,
  int pageSize = 20,
}) => pageNum <= 1
    ? {'page_size': pageSize, 'page_num': 1}
    : {'offset': pageSize * (pageNum - 1)};

abstract final class SearchHttp {
  // 获取搜索建议
  @pragma('vm:notify-debugger-on-exception')
  static Future<LoadingState<SearchSuggestModel>> searchSuggest({
    required String term,
  }) async {
    final res = await Request().get(
      Api.searchSuggest,
      queryParameters: await WbiSign.makSign({
        'term': term,
        'highlight': 0,
        'spmid': 333.1365,
        'web_location': 333.1365,
      }),
    );
    final resData = res.data;
    if (resData is Map && resData['code'] == 0) {
      try {
        return Success(SearchSuggestModel.fromJson(resData['data']['result']));
      } catch (_) {
        if (kDebugMode) rethrow;
      }
    }
    return const Error(null);
  }

  // 分类搜索
  @pragma('vm:notify-debugger-on-exception')
  static Future<LoadingState<R>> searchByType<R extends SearchNumData>({
    required SearchType searchType,
    required String keyword,
    required page,
    String? order,
    int? duration,
    int? tids,
    int? orderSort,
    int? userType,
    int? categoryId,
    int? pubBegin,
    int? pubEnd,
    String? gaiaVtoken,
    required ValueChanged<String> onSuccess,
  }) async {
    final params = await WbiSign.makSign({
      'search_type': searchType.name,
      'keyword': keyword,
      'page': page,
      if (order != null && order.isNotEmpty) 'order': order,
      'duration': ?duration,
      'tids': ?tids,
      'order_sort': ?orderSort,
      'user_type': ?userType,
      'category_id': ?categoryId,
      'pubtime_begin_s': ?pubBegin,
      'pubtime_end_s': ?pubEnd,
      'page_size': 20,
      'platform': 'pc',
      'web_location': 1430654,
      'gaia_vtoken': ?gaiaVtoken,
    });
    final res = await Request().get(
      searchType.api,
      queryParameters: params,
      options: Options(
        headers: {
          if (gaiaVtoken != null) 'cookie': 'x-bili-gaia-vtoken=$gaiaVtoken',
          'origin': 'https://search.bilibili.com',
          'referer':
              'https://search.bilibili.com/${searchType.name}?keyword=${Uri.encodeFull(keyword)}',
          'user-agent': BrowserUa.pc,
        },
      ),
    );
    final resData = res.data;
    if (resData is Map) {
      if (resData['code'] == 0) {
        final Map<String, dynamic> dataData = resData['data'];
        final vVoucher = dataData['v_voucher'];
        if (vVoucher != null) {
          // RequestUtils.validate(vVoucher, onSuccess);
          return const Error('触发风控');
        }
        try {
          return Success(
            switch (searchType) {
              .all => SearchVideoData.fromSearchAll(dataData),
              .video => SearchVideoData.fromJson(dataData),
              .media_bangumi || .media_ft => SearchPgcData.fromJson(dataData),
              .live_room => SearchLiveData.fromJson(dataData),
              .bili_user => SearchUserData.fromJson(dataData),
              .article => SearchArticleData.fromJson(dataData),
            } as R,
          );
        } catch (e, s) {
          return Error('$e\n\n$s');
        }
      } else {
        return Error(resData['message'], code: resData['code']);
      }
    } else {
      return const Error('服务器错误');
    }
  }

  /// 把 1-based 的 part 号映射到列表下标；越界 / part<=0 返回 null（不回落第一 P）。
  /// part == null 表示未指定分P，默认取第一个（语义不变）。
  @visibleForTesting
  static int? indexForPart(int? part, int length) {
    if (part == null) {
      return length > 0 ? 0 : null;
    }
    if (part <= 0 || part > length) {
      return null;
    }
    return part - 1;
  }

  static Future<int?> ab2c({dynamic aid, dynamic bvid, int? part}) async {
    return (await ab2cWithDimension(aid: aid, bvid: bvid, part: part))?.cid;
  }

  static Future<PageItem?> ab2cWithDimension({
    dynamic aid,
    dynamic bvid,
    int? part,
  }) async {
    final res = await Request().get(
      Api.ab2c,
      queryParameters: {'aid': ?aid, 'bvid': ?bvid},
    );
    if (res.data['code'] == 0) {
      if (res.data['data'] case List list) {
        final index = indexForPart(part, list.length);
        if (index == null) {
          SmartDialog.showToast('该分P不存在');
          return null;
        }
        return PageItem.fromJson(list[index]);
      }
      return null;
    } else {
      SmartDialog.showToast("ab2c error: ${res.data['message']}");
      return null;
    }
  }

  static Future<LoadingState<PgcInfoModel>> pgcInfo({
    dynamic seasonId,
    dynamic epId,
  }) async {
    final res = await Request().get(
      Api.pgcInfo,
      queryParameters: {'season_id': ?seasonId, 'ep_id': ?epId},
    );
    if (res.data['code'] == 0) {
      return Success(PgcInfoModel.fromJson(res.data['result']));
    } else {
      return apiError(res.data);
    }
  }

  static Future<LoadingState<PgcInfoModel>> pugvInfo({
    dynamic seasonId,
    dynamic epId,
  }) async {
    final res = await Request().get(
      Api.pugvInfo,
      queryParameters: {'season_id': ?seasonId, 'ep_id': ?epId},
    );
    if (res.data['code'] == 0) {
      return Success(PgcInfoModel.fromJson(res.data['data']));
    } else {
      return apiError(res.data);
    }
  }

  // static Future<LoadingState> episodeInfo({dynamic epId}) async {
  //   final res = await Request().get(
  //     Api.episodeInfo,
  //     queryParameters: {
  //       'ep_id': ?epId,
  //     },
  //   );
  //   if (res.data['code'] == 0) {
  //     return Success(res.data['data']);
  //   } else {
  //     return apiError(res.data);
  //   }
  // }

  static Future<LoadingState<SearchTrendingData>> searchTrending({
    int limit = 30,
    bool needsTop = false,
  }) async {
    final res = await Request().get(
      Api.searchTrending,
      queryParameters: {'limit': limit},
    );
    if (res.data['code'] == 0) {
      return Success(
        SearchTrendingData.fromJson(res.data['data'], needsTop: needsTop),
      );
    } else {
      return apiError(res.data);
    }
  }

  static Future<LoadingState<SearchRcmdData>> searchRecommend() async {
    final res = await Request().get(
      Api.searchRecommend,
      queryParameters: {
        'build': 8430300,
        'channel': 'master',
        'version': '8.43.0',
        'c_locale': 'zh_CN',
        'mobi_app': 'android',
        'platform': 'android',
        's_locale': 'zh_CN',
        'from': 2,
      },
    );
    if (res.data['code'] == 0) {
      return Success(SearchRcmdData.fromJson(res.data['data']));
    } else {
      return apiError(res.data);
    }
  }

  static Future<LoadingState<TopicPubSearchData>> topicPubSearch({
    required String keywords,
    String content = '',
    required int pageNum,
  }) async {
    final res = await Request().get(
      Api.topicPubSearch,
      queryParameters: {
        'keywords': keywords,
        'content': content,
        ...topicPubSearchPaging(pageNum: pageNum),
        'web_location': 333.1365,
      },
    );
    if (res.data['code'] == 0) {
      return Success(TopicPubSearchData.fromJson(res.data['data']));
    } else {
      return apiError(res.data);
    }
  }
}
