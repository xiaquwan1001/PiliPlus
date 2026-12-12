import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:piliplusplus/http/api.dart';
import 'package:piliplusplus/http/constants.dart';
import 'package:piliplusplus/http/error_msg.dart';
import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/http/retry_interceptor.dart';
import 'package:piliplusplus/http/user.dart';
import 'package:piliplusplus/utils/accounts.dart';
import 'package:piliplusplus/utils/accounts/account.dart';
import 'package:piliplusplus/utils/accounts/account_manager/account_mgr.dart';
import 'package:piliplusplus/utils/connectivity_utils.dart';
import 'package:piliplusplus/utils/global_data.dart';
import 'package:piliplusplus/utils/login_utils.dart';
import 'package:piliplusplus/utils/storage_pref.dart';
import 'package:piliplusplus/utils/utils.dart';
import 'package:piliplusplus/utils/wbi_sign.dart';
import 'package:brotli/brotli.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:dio_http2_adapter/dio_http2_adapter.dart';
import 'package:flutter/foundation.dart'
    show debugPrint, kDebugMode, visibleForTesting;

class Request {
  static final gzip = ZLibDecoder(gzip: true);
  static const brotli = BrotliDecoder();

  static final Request _instance = Request._internal();
  static late AccountManager accountManager;
  static final _enableHttp2 = Pref.enableHttp2;
  static late final Dio dio;
  static Dio? _http11Dio;
  static Dio get http11Dio =>
      _http11Dio ??= _enableHttp2 ? _cloneHttp11Dio() : dio;
  factory Request() => _instance;

  /// 设置cookie
  static Future<void> setCookie() {
    accountManager = AccountManager();
    dio.interceptors.add(accountManager);

    if (Accounts.main.isLogin) {
      final coin = Pref.userInfoCache?.money;
      if (coin == null) {
        setCoin();
      } else {
        GlobalData().coins = coin;
      }
    }

    return activateCookies(
      refresh: Accounts.refresh,
      setWebCookie: () async {
        await LoginUtils.setWebCookie();
      },
    );
  }

  /// 按真实依赖顺序激活 cookie：`refresh` 完成后才调 `setWebCookie`。
  /// 单点失败降级继续（不抛到启动链），但用 debugPrint 留痕可观测。
  @visibleForTesting
  static Future<void> activateCookies({
    required Future<void> Function() refresh,
    required Future<void> Function() setWebCookie,
  }) async {
    try {
      await refresh();
    } catch (e, s) {
      debugPrint('setCookie: Accounts.refresh 失败（降级继续）: $e\n$s');
    }
    try {
      await setWebCookie();
    } catch (e, s) {
      debugPrint('setCookie: setWebCookie 失败（降级继续）: $e\n$s');
    }
  }

  static Future<void> setCoin() async {
    final res = await UserHttp.getCoin();
    if (res case Success(:final response)) {
      GlobalData().coins = response;
    }
  }

  /// 「先置位再请求」的互斥：请求失败必须回滚，否则本进程不会再重试 buvid 激活。
  @visibleForTesting
  static Future<void> activateTask({
    required bool Function() isActivated,
    required void Function(bool value) setActivated,
    required Future<void> Function() task,
  }) async {
    if (isActivated()) return;
    setActivated(true);
    try {
      await task();
    } catch (_) {
      setActivated(false);
    }
  }

  static Future<void> buvidActive(Account account) => activateTask(
    isActivated: () => account.activated,
    setActivated: (value) => account.activated = value,
    task: () => _activateBuvid(account),
  );

  static Future<void> _activateBuvid(Account account) async {
    // final html = await Request().get(Api.dynamicSpmPrefix,
    //     options: Options(extra: {'account': account}));
    // final String spmPrefix = _spmPrefixExp.firstMatch(html.data)!.group(1)!;
    final String randPngEnd = base64.encode([
      ...Iterable<int>.generate(32, (_) => Utils.random.nextInt(256)),
      0,
      0,
      0,
      0,
      73,
      69,
      78,
      68,
      ...Iterable<int>.generate(4, (_) => Utils.random.nextInt(256)),
    ]);

    final jsonData = json.encode({
      '3064': 1,
      '39c8': '333.1387.fp.risk',
      '3c43': {
        'adca': 'Linux',
        'bfe9': randPngEnd.substring(randPngEnd.length - 50),
      },
    });

    await Request().post(
      Api.activateBuvidApi,
      data: {'payload': jsonData},
      options: Options(
        extra: {'account': account},
        contentType: Headers.jsonContentType,
      ),
    );
  }

  static Dio _cloneHttp11Dio() {
    final h11 = dio.clone(
      httpClientAdapter:
          (dio.httpClientAdapter as Http2Adapter).fallbackAdapter,
    );
    final interceptors = h11.interceptors;
    for (var i = 0; i < interceptors.length; i++) {
      final elem = interceptors[i];
      if (elem is RetryInterceptor) {
        interceptors[i] = elem.copyWith(client: h11);
        break;
      }
    }
    return h11;
  }

  /// 证书放宽的唯一开关：debug 或用户显式开启，代理模式不再额外放宽。
  /// 与 `main.dart` 的 `_CustomHttpOverrides` 保持同一语义。
  ///
  /// 刻意**不**收 `enableSystemProxy`：代理只决定 `findProxy` /
  /// `ConnectionManager` 的连接方式，不参与「要不要信任任意证书」的判断。
  /// 旧参数是死参，让 `test/http/request_config_test.dart` 能断言一个
  /// 并不存在的接线（恒真）。
  @visibleForTesting
  static bool trustAnyCertificate({
    required bool debugMode,
    required bool prefAllow,
  }) => debugMode || prefAllow;

  static (IOHttpClientAdapter, ConnectionManager?) _createPool() {
    final bool enableSystemProxy;
    late final String systemProxyHost;
    late final int? systemProxyPort;
    if (Pref.enableSystemProxy) {
      systemProxyHost = Pref.systemProxyHost;
      systemProxyPort = int.tryParse(Pref.systemProxyPort);
      enableSystemProxy = systemProxyPort != null && systemProxyHost.isNotEmpty;
    } else {
      enableSystemProxy = false;
    }

    final trustBadCertificate = trustAnyCertificate(
      debugMode: kDebugMode,
      prefAllow: Pref.badCertificateCallback,
    );
    final http11Adapter = IOHttpClientAdapter(
      createHttpClient: () => HttpClient()
        ..idleTimeout = const Duration(seconds: 15)
        ..autoUncompress =
            false // Http2Adapter没有自动解压, 统一行为
        ..findProxy = enableSystemProxy
            ? ((_) => 'PROXY $systemProxyHost:$systemProxyPort')
            : null
        ..badCertificateCallback = trustBadCertificate
            ? (_, _, _) => true
            : null,
    );

    final connectionManager = _enableHttp2
        ? ConnectionManager(
            idleTimeout: const Duration(seconds: 15),
            onClientCreate: enableSystemProxy
                ? (_, config) => config
                    ..proxy = Uri(
                      scheme: 'http',
                      host: systemProxyHost,
                      port: systemProxyPort,
                    )
                    ..onBadCertificate = trustBadCertificate
                        ? (_) => true
                        : null
                : trustBadCertificate
                ? (_, config) => config.onBadCertificate = (_) => true
                : null,
          )
        : null;
    return (http11Adapter, connectionManager);
  }

  @pragma('vm:notify-debugger-on-exception')
  /// 连通性变化时重建连接池并广播恢复信号。
  ///
  /// 只由 [startNetworkWatch] 调用：`Request` 的构造在**纯 Dart 测试里也会发生**，
  /// 而 `Connectivity().onConnectivityChanged` 依赖 `ServicesBinding`（平台
  /// EventChannel），在未初始化 binding 的测试中会抛
  /// `Binding has not yet been initialized`（Batch3 集成时真实打红过 gate int）。
  static void resetAdaptersForNetworkChange() {
    _resetAdaptersForNetworkChange();
  }

  /// 启动连通性监听（必须在 `WidgetsFlutterBinding.ensureInitialized()` 之后）。
  /// 幂等：重复调用无副作用。
  static void startNetworkWatch() {
    ConnectivityUtils.watchConnectivity(_resetAdaptersForNetworkChange);
  }

  static void _resetAdaptersForNetworkChange() {
    try {
      final (h11, connectionManager) = _createPool();
      final old = dio.httpClientAdapter;
      if (old is Http2Adapter && connectionManager != null) {
        final oldManager = old.connectionManager;
        final oldFallback = old.fallbackAdapter;
        old
          ..connectionManager = connectionManager
          ..fallbackAdapter = h11;
        // 优雅关闭：`force: true` 会强杀在途请求，下载会留下半截文件。
        oldManager.close();
        oldFallback.close();
        _http11Dio?.httpClientAdapter = h11;
      } else {
        dio.httpClientAdapter = h11;
        old.close();
      }
    } catch (_) {}
  }

  /// connect/receive/send 的默认超时；单请求可用 `Options` 覆盖。
  /// send 超时不可省：服务端不读 body 时上传会永久挂起。
  @visibleForTesting
  static const requestTimeout = Duration(milliseconds: 10000);

  /// 上传请求体的墙钟上限（dio 的 `sendTimeout` 是整个 body 的时长，不是空闲
  /// 超时）。不能与 [requestTimeout] 共用 10s：弱网 1.5Mbps 传 2MB 头像要
  /// ~11s，共用会掐死正常上传；60s 仍能兜住「服务端不读 body 永久挂起」。
  @visibleForTesting
  static const requestSendTimeout = Duration(seconds: 60);

  @visibleForTesting
  static BaseOptions buildBaseOptions({required bool enableHttp2}) =>
      BaseOptions(
        //请求基地址,可以包含子路径
        baseUrl: HttpString.apiBaseUrl,
        //连接服务器超时时间，单位是毫秒.
        connectTimeout: requestTimeout,
        //响应流上前后两次接受到数据的间隔，单位为毫秒。
        receiveTimeout: requestTimeout,
        //发送请求体超时时间（整个 body，不是空闲间隔），单位为毫秒。
        sendTimeout: requestSendTimeout,
        //Http请求头.
        headers: {
          'user-agent': 'Dart/3.6 (dart:io)', // Http2Adapter不会自动添加标头
          if (!enableHttp2) 'connection': 'keep-alive',
          'accept-encoding': 'br,gzip',
        },
        responseDecoder: _responseDecoder, // Http2Adapter没有自动解压
        persistentConnection: true,
      );

  /*
   * config it and create
   */
  Request._internal() {
    final options = buildBaseOptions(enableHttp2: _enableHttp2);

    final (h11, connectionManager) = _createPool();

    dio = Dio(options)
      ..httpClientAdapter = _enableHttp2
          ? Http2Adapter(connectionManager, fallbackAdapter: h11)
          : h11;

    // 先于其他Interceptor
    if (Pref.retryCount != 0) {
      dio.interceptors.add(
        RetryInterceptor(dio, Pref.retryCount, Pref.retryDelay),
      );
    }

    // 日志拦截器 输出请求、响应内容
    if (kDebugMode) {
      dio.interceptors.add(
        LogInterceptor(
          request: false,
          requestHeader: false,
          responseHeader: false,
        ),
      );
    }

    dio
      ..transformer = BackgroundTransformer()
      ..options.validateStatus = (int? status) {
        return status != null && status >= 200 && status < 300;
      };
  }

  /// 统一响应格式：非 Map body（且未显式豁免）落地为可读错误，
  /// 避免业务层 `res.data['code']` 抛 `NoSuchMethodError`。
  @visibleForTesting
  static Response normalizeResponse(Response response) {
    final options = response.requestOptions;
    if (options.responseType == ResponseType.plain ||
        options.responseType == ResponseType.bytes ||
        options.responseType == ResponseType.stream ||
        options.extra['allowNonMap'] == true) {
      return response;
    }
    final data = response.data;
    if (data is Map) {
      return response;
    }
    return Response(
      data: {'code': -1, 'message': '响应格式异常'},
      statusCode: response.statusCode,
      statusMessage: response.statusMessage,
      headers: response.headers,
      requestOptions: options,
      isRedirect: response.isRedirect,
      redirects: response.redirects,
      extra: response.extra,
    );
  }

  /// DioException → 伪 Response：保留服务端 body/headers，保留 body 内的 int
  /// `code`（如 HTTP 4xx JSON 中的 -352/-412），无效时回填 -1，并通过
  /// `extra['dioErrorType']` 保留可区分的错误类型（cancel 等）。
  @visibleForTesting
  static Future<Response> dioErrorResponse(DioException e) async {
    final options = e.requestOptions.copyWith(
      extra: {...e.requestOptions.extra, 'dioErrorType': e.type.name},
    );
    // 429/5xx 等 HTTP 状态码优先给风控/限流文案，其余回退到 dio 错误类型文案。
    final message =
        errorMessage(e.response?.statusCode) ??
        await AccountManager.dioError(e);
    final raw = e.response?.data;
    final rawCode = raw is Map ? raw['code'] : null;
    final code = rawCode is int ? rawCode : -1;
    final Map data;
    if (raw is Map) {
      data = {
        ...raw,
        'code': code,
        if (!raw.containsKey('message')) 'message': message,
      };
    } else {
      data = {
        'code': code,
        'message': message,
        if (raw != null && raw != '') 'data': raw,
      };
    }
    return Response(
      data: data,
      statusCode: e.response?.statusCode ?? -1,
      statusMessage: e.response?.statusMessage,
      headers: e.response?.headers,
      requestOptions: options,
    );
  }

  /// wbi 风控失败码：命中即作废旧 key 并重放一次。
  @visibleForTesting
  static const wbiRiskCode = -352;

  /// `Options.extra` 键：本请求命中 [wbiRiskCode] 时**不得重放**（写接口非幂等，
  /// 重放等于重复提交）。作废旧 key 仍然做，交给下一次请求用新 key。
  static const wbiNoReplayExtra = 'wbiNoReplay';

  /// 统一请求出口的 wbi 自愈：
  /// [send] 的响应命中 [wbiRiskCode] 且本次请求带 wbi 签名（参数里有 `w_rid`）时，
  /// `invalidate()` 后重新取 key、重算 `wts`/`w_rid` 并**重放一次**；重放结果原样
  /// 返回，不再第二次重放（防抖 + 防死循环）。非 wbi 请求完全不碰。
  ///
  /// 重放阶段的取 key 失败折成 `{code: -352, message: <error_msg 文案>}` 的伪
  /// Response（与 [dioErrorResponse] 同一口径），[WbiKeyUnavailable] 不许冒到 UI。
  ///
  /// [extra] 即调用方的 `Options.extra`：带 [wbiNoReplayExtra] 的请求只作废旧
  /// key、不重放。
  @visibleForTesting
  static Future<Response> withWbiRecovery({
    required Map<String, dynamic>? queryParameters,
    required Object? data,
    required Future<Response> Function() send,
    Map<String, dynamic>? extra,
  }) async {
    final res = await send();
    final signed = _wbiSignedParams(queryParameters, data);
    final body = res.data;
    if (signed == null || body is! Map || body['code'] != wbiRiskCode) {
      return res;
    }
    await WbiSign.invalidate();
    if (extra?[wbiNoReplayExtra] == true) return res;
    try {
      await _resign(signed);
    } on WbiKeyUnavailable {
      return Response(
        data: {'code': wbiRiskCode, 'message': errorMessage(wbiRiskCode)},
        statusCode: -1,
        requestOptions: res.requestOptions,
      );
    }
    return send();
  }

  /// wbi 签名落在哪：query（绝大多数接口）或 body（`msg` / `live` 走 `data:`）。
  static Map<dynamic, dynamic>? _wbiSignedParams(
    Map<String, dynamic>? queryParameters,
    Object? data,
  ) {
    if (queryParameters != null && queryParameters.containsKey('w_rid')) {
      return queryParameters;
    }
    if (data is Map && data.containsKey('w_rid')) return data;
    return null;
  }

  /// 就地重签：写回同一个参数对象，[withWbiRecovery] 的 `send` 闭包复用它。
  static Future<void> _resign(Map<dynamic, dynamic> params) async {
    final mixinKey = await WbiSign.getWbiKeys();
    if (mixinKey.isEmpty) throw const WbiKeyUnavailable();
    final resignable = <String, Object>{
      for (final MapEntry(:key, :value) in params.entries)
        if (key is String && value != null && key != 'w_rid' && key != 'wts')
          key: value as Object,
    };
    WbiSign.encWbi(resignable, mixinKey);
    params['wts'] = resignable['wts'];
    params['w_rid'] = resignable['w_rid'];
  }

  /*
   * get请求
   */
  Future<Response> get<T>(
    String url, {
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
  }) {
    Future<Response> send() async {
      try {
        return normalizeResponse(
          await dio.get<T>(
            url,
            queryParameters: queryParameters,
            options: options,
            cancelToken: cancelToken,
          ),
        );
      } on DioException catch (e) {
        return dioErrorResponse(e);
      }
    }

    return withWbiRecovery(
      queryParameters: queryParameters,
      data: null,
      send: send,
      extra: options?.extra,
    );
  }

  /*
   * post请求
   */
  Future<Response> post<T>(
    String url, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
  }) {
    Future<Response> send() async {
      try {
        return normalizeResponse(
          await dio.post<T>(
            url,
            data: data,
            queryParameters: queryParameters,
            options: options,
            cancelToken: cancelToken,
          ),
        );
      } on DioException catch (e) {
        AccountManager.toast(e);
        return dioErrorResponse(e);
      }
    }

    return withWbiRecovery(
      queryParameters: queryParameters,
      data: data,
      send: send,
      extra: options?.extra,
    );
  }

  Future<Response> request<T>(
    String url, {
    Map<String, dynamic>? queryParameters,
    Object? data,
    Options? options,
    CancelToken? cancelToken,
  }) {
    Future<Response> send() async {
      try {
        return normalizeResponse(
          await dio.request<T>(
            url,
            data: data,
            queryParameters: queryParameters,
            options: options,
            cancelToken: cancelToken,
          ),
        );
      } on DioException catch (e) {
        return dioErrorResponse(e);
      }
    }

    return withWbiRecovery(
      queryParameters: queryParameters,
      data: data,
      send: send,
      extra: options?.extra,
    );
  }

  /*
   * 下载文件
   */
  Future<Response> downloadFile(
    String urlPath,
    String savePath, {
    CancelToken? cancelToken,
  }) async {
    try {
      return await dio.download(
        urlPath,
        savePath,
        cancelToken: cancelToken,
        // onReceiveProgress: (int count, int total) {
        // 进度
        // if (kDebugMode) debugPrint("$count $total");
        // },
      );
      // if (kDebugMode) debugPrint('downloadFile success: ${response.data}');
    } on DioException catch (e) {
      // if (kDebugMode) debugPrint('downloadFile error: $e');
      return Response(
        data: {'message': await AccountManager.dioError(e)},
        statusCode: e.response?.statusCode ?? -1,
        requestOptions: e.requestOptions,
      );
    }
  }

  static List<int> responseBytesDecoder(
    List<int> responseBytes,
    Map<String, List<String>> headers,
  ) => switch (headers['content-encoding']?.firstOrNull) {
    'gzip' => gzip.convert(responseBytes),
    'br' => brotli.convert(responseBytes),
    _ => responseBytes,
  };

  static String _responseDecoder(
    List<int> responseBytes,
    RequestOptions options,
    ResponseBody responseBody,
  ) => utf8.decode(
    responseBytesDecoder(responseBytes, responseBody.headers),
    allowMalformed: true,
  );
}
