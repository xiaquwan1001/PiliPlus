import 'dart:io';

import 'package:piliplusplus/build_config.dart';
import 'package:piliplusplus/common/constants.dart';
import 'package:piliplusplus/common/widgets/back_detector.dart';
import 'package:piliplusplus/common/widgets/content_scaler.dart';
import 'package:piliplusplus/common/widgets/custom_toast.dart';
import 'package:piliplusplus/common/widgets/route_aware_mixin.dart';
import 'package:piliplusplus/common/widgets/scroll_behavior.dart';
import 'package:piliplusplus/http/init.dart';
import 'package:piliplusplus/models/common/theme/theme_color_type.dart';
import 'package:piliplusplus/plugin/pl_player/utils/fullscreen.dart';
import 'package:piliplusplus/router/app_pages.dart';
import 'package:piliplusplus/services/account_service.dart';
import 'package:piliplusplus/services/download/download_service.dart';
import 'package:piliplusplus/services/logger.dart';
import 'package:piliplusplus/services/service_locator.dart';
import 'package:piliplusplus/utils/cache_manager.dart';
import 'package:piliplusplus/utils/cache_policy.dart';
import 'package:piliplusplus/utils/date_utils.dart';
import 'package:nativeapi/nativeapi.dart' as nativeapi;
import 'package:piliplusplus/utils/desktop/calc_window_position.dart';
import 'package:piliplusplus/utils/device_utils.dart';
import 'package:piliplusplus/utils/extension/core_palettes_ext.dart';
import 'package:piliplusplus/utils/extension/get_ext.dart';
import 'package:piliplusplus/utils/extension/theme_ext.dart';
import 'package:piliplusplus/utils/font_utils.dart';
import 'package:piliplusplus/utils/ios/pip_helper.dart';
import 'package:piliplusplus/utils/json_file_handler.dart';
import 'package:piliplusplus/utils/max_screen_size.dart';
import 'package:piliplusplus/utils/path_utils.dart';
import 'package:piliplusplus/utils/platform_utils.dart';
import 'package:piliplusplus/utils/request_utils.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:piliplusplus/utils/storage_key.dart';
import 'package:piliplusplus/utils/storage_pref.dart';
import 'package:piliplusplus/utils/theme_utils.dart';
import 'package:piliplusplus/utils/utils.dart';
import 'package:catcher_2/catcher_2.dart';
import 'package:collection/collection.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:dynamic_color/dynamic_color.dart' show DynamicColorPlugin;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_displaymode/flutter_displaymode.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:screen_brightness_platform_interface/screen_brightness_platform_interface.dart';
import 'package:window_manager/window_manager.dart';

WebViewEnvironment? webViewEnvironment;

/// 隐藏系统栏期间整棵树继续沿用的安全区，引用计数令牌（F3-08）。
///
/// 系统栏一藏起来 `MediaQuery.padding` 就塌成 0，全屏图片查看器靠这个 override
/// 把「藏起来之前」的安全区继续喂给 `MyApp._builder`。旧实现是一个
/// `EdgeInsets? tmpPadding` 全局单值 + 无条件置 null：两个查看器交叉打开时先完成
/// 的那个会把后者还在用的安全区清掉。改成谁 hold 谁 release，最后一个 release
/// 才真正清空；[hold] 返回的 release 幂等。
final SystemBarPaddingHold systemBarPaddingHold = SystemBarPaddingHold();

class SystemBarPaddingHold {
  final List<EdgeInsets> _held = <EdgeInsets>[];

  /// 当前生效的安全区（最后一个 hold 的值），没有 hold 时为 null。
  EdgeInsets? get value => _held.isEmpty ? null : _held.last;

  int get holdCount => _held.length;

  VoidCallback hold(EdgeInsets padding) {
    _held.add(padding);
    var released = false;
    return () {
      if (released) return;
      released = true;
      // EdgeInsets 是值相等：同一份 padding 重复 hold 时 remove 掉的等价项
      // 与自己的计数效果一致。
      _held.remove(padding);
    };
  }
}

Future<void> _initDownPath() async {
  if (PlatformUtils.isDesktop) {
    final customDownPath = Pref.downloadPath;
    if (customDownPath != null && customDownPath.isNotEmpty) {
      try {
        final dir = Directory(customDownPath);
        if (!dir.existsSync()) {
          await dir.create(recursive: true);
        }
        downloadPath = customDownPath;
      } catch (e) {
        downloadPath = defDownloadPath;
        await GStorage.setting.delete(SettingBoxKey.downloadPath);
        if (kDebugMode) {
          debugPrint('download path error: $e');
        }
      }
    } else {
      downloadPath = defDownloadPath;
    }
  } else if (Platform.isAndroid) {
    downloadPath = await resolveAndroidDownloadPath(
      () async => (await getExternalStorageDirectory())?.path,
    );
  } else {
    downloadPath = defDownloadPath;
  }
}

Future<void> _initTmpPath() async {
  try {
    tmpDirPath = (await getTemporaryDirectory()).path;
  } catch (e) {
    // 无 HOME/XDG 的 Linux 会话里 `getTemporaryDirectory()` 会抛
    // MissingPlatformDirectoryException，而 tmpDirPath 是 late final：先用系统临时
    // 目录顶上，再把失败交给 runStartupSteps 记日志（Batch4 F3-01）。
    tmpDirPath = Directory.systemTemp.path;
    rethrow;
  }
}

Future<void> _initAppPath() async {
  appSupportDirPath = (await getApplicationSupportDirectory()).path;
}

/// 按设备物理内存分级设置图片内存缓存上限（拿不到内存信息时用 64MiB）。
Future<void> _initImageCache() async {
  final int? deviceMemoryMb = await _deviceMemoryMb();
  PaintingBinding.instance.imageCache.maximumSizeBytes = deviceMemoryMb == null
      ? 64 * 1024 * 1024
      : imageCacheBudgetBytes(deviceMemoryMb);
}

Future<int?> _deviceMemoryMb() async {
  try {
    if (Platform.isAndroid) {
      return (await DeviceInfoPlugin().androidInfo).physicalRamSize;
    }
    if (Platform.isIOS) {
      return (await DeviceInfoPlugin().iosInfo).physicalRamSize;
    }
  } catch (e) {
    if (kDebugMode) debugPrint('device memory error: $e');
  }
  return null;
}

/// 系统内存压力时丢掉图片缓存，避免被系统 OOM kill。
final class _ImageCacheMemoryObserver with WidgetsBindingObserver {
  const _ImageCacheMemoryObserver();

  @override
  void didHaveMemoryPressure() {
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
  }
}

/// 应用回前台时重取动态 palette：换壁纸 / 系统配色后 dynamic_color 插件
/// 不会主动通知，只有回前台重读。主题重建走 `Get.updateMyAppTheme()`——与设置页
/// 「动态取色 关→开」同一入口，不另造一套。
final class _DynamicPaletteLifecycleObserver with WidgetsBindingObserver {
  const _DynamicPaletteLifecycleObserver();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 生命周期回调是同步签名，`onAppLifecycleState` 的 Future 只能丢弃：
    // 平台异常与 missing plugin 已由 `initPlatformState`/`OptionalMethodChannel`
    // 处理，这里只为其余异步异常兜底，避免变成未捕获的 zone 错误。
    MyApp.onAppLifecycleState(
      state,
      isDynamicColor: () => Pref.dynamicColor,
      refreshPalette: MyApp.refreshDynamicPalette,
      applyTheme: Get.updateMyAppTheme,
    ).catchError((Object e, StackTrace s) {
      if (kDebugMode) debugPrint('resume palette refresh failed: $e');
    });
  }
}

/// 启动阶段的一步初始化（名字只用于日志）。
typedef StartupStep = ({String name, Future<void> Function() run});

/// 并发执行 [steps]（与原来的 `Future.wait` 语义一致），任何一步抛异常都只交给
/// [onError] 记录，不再往外抛。
///
/// `main()` 里 `runApp` 与桌面端 `window.show()` 全在初始化之后：只要这里冒一个
/// 异常，`main()` 就以错误完成，用户看到的是「双击图标没反应、进程却活着」。
/// 降级值由各步骤自己填，这里只保证初始化链路不断（Batch4 F3-01）。
Future<void> runStartupSteps(
  List<StartupStep> steps, {
  void Function(StartupStep step, Object error, StackTrace stack)? onError,
}) async {
  Future<void> guard(StartupStep step) async {
    try {
      await step.run();
    } catch (error, stack) {
      onError?.call(step, error, stack);
    }
  }

  await Future.wait([for (final step in steps) guard(step)]);
}

void _onStartupError(StartupStep step, Object error, StackTrace stack) {
  logger.e('startup: ${step.name} init failed', error: error, stackTrace: stack);
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await runStartupSteps([
    (name: 'appPath', run: _initAppPath),
  ], onError: _onStartupError);
  try {
    await GStorage.init();
  } catch (e) {
    await Utils.copyText(e.toString(), needToast: false);
    if (kDebugMode) debugPrint('GStorage init error: $e');
    DeviceUtils.exitApp();
  }
  // 界面缩放的运行时来源（方案 A）：binding 不再持有缩放值。
  contentScale.value = Pref.uiScale;
  WidgetsBinding.instance.addObserver(const _ImageCacheMemoryObserver());
  WidgetsBinding.instance.addObserver(
    const _DynamicPaletteLifecycleObserver(),
  );
  await runStartupSteps([
    (name: 'downPath', run: _initDownPath),
    (name: 'tmpPath', run: _initTmpPath),
    (name: 'imageCache', run: _initImageCache),
    (name: 'cacheManager', run: CacheManager.ensureInitialized),
    (
      name: 'font',
      run: () async {
        await FontUtils.init();
      },
    ),
  ], onError: _onStartupError);
  Get
    ..lazyPut(AccountService.new)
    ..lazyPut(DownloadService.new);
  HttpOverrides.global = _CustomHttpOverrides();

  if (PlatformUtils.isMobile) {
    if (Platform.isAndroid) MaxScreenSize.init();
    await Future.wait([
      if (Pref.horizontalScreen) ?fullMode() else ?portraitUpMode(),
      setupServiceLocator(),
      if (Platform.isIOS) IOSPipHelper.init(),
    ]);
  } else if (Platform.isWindows) {
    // Windows 不接 setupServiceLocator()（B2-20）：仓库锁定的 audio_service
    // 只声明了 android/ios/macos/web 平台（Linux 由 audio_service_mpris 补），
    // 没有 Windows 实现，`AudioService.init` 会在启动时抛 MissingPluginException。
    // 因此 `videoPlayerServiceHandler` 在 Windows 恒为 null：设置页的后台音频/
    // 画中画项都在 `PlatformUtils.isMobile`/PiP 平台判定之后，且不再用 `!` 解包
    // （见 play_settings.dart）。
    if (await WebViewEnvironment.getAvailableVersion() != null) {
      webViewEnvironment = await WebViewEnvironment.create(
        settings: WebViewEnvironmentSettings(
          userDataFolder: path.join(appSupportDirPath, 'flutter_inappwebview'),
        ),
      );
    }
  } else if (Platform.isMacOS || Platform.isLinux) {
    await setupServiceLocator();
  }

  Request();
  // 连通性监听必须在 binding 初始化之后显式启动：放到 Request 构造里会让纯 Dart 测试
  // （构造 Request 但不初始化 binding）抛 `Binding has not yet been initialized`。
  Request.startNetworkWatch();
  await Request.setCookie();
  RequestUtils.syncHistoryStatus();

  SmartDialog.config.toast = SmartConfigToast(displayType: .onlyRefresh);

  FocusManager.instance.addEarlyKeyEventHandler(_onKeyEvent);

  if (PlatformUtils.isMobile) {
    SystemChrome.setEnabledSystemUIMode(.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        statusBarColor: Colors.transparent,
        systemNavigationBarContrastEnforced: false,
      ),
    );
    if (Platform.isAndroid) {
      FlutterDisplayMode.supported.then((mode) {
        final String? storageDisplay = GStorage.setting.get(
          SettingBoxKey.displayMode,
        );
        DisplayMode? displayMode;
        if (storageDisplay != null) {
          displayMode = mode.firstWhereOrNull(
            (e) => e.toString() == storageDisplay,
          );
        }
        FlutterDisplayMode.setPreferredMode(displayMode ?? DisplayMode.auto);
      });
    } else {
      ScreenBrightnessPlatform.instance.setAutoReset(false);
    }
  }

  if (Pref.dynamicColor) {
    await MyApp.initPlatformState();
  }

  if (Pref.enableLog) {
    // 异常捕获 logo记录
    final customParameters = {
      'Build Time': DateFormatUtils.format(
        BuildConfig.buildTime,
        format: DateFormatUtils.longFormatDs,
      ),
      'Commit Hash': BuildConfig.commitHash,
      'MPV Api Version':
          '${NativePlayer.apiVersion >> 16}.${NativePlayer.apiVersion & 0xFFFF}',
    };
    final fileHandler = await JsonFileHandler.init();

    Catcher2(
      [?fileHandler, const ConsoleHandler()],
      const MyApp(),
      logger: logger,
      customParameters: customParameters,
    );
  } else {
    runApp(const MyApp());
  }

  if (PlatformUtils.isDesktop) {
    final window = WindowManager.instance.getCurrent();
    if (window != null) {
      final showTitleBar = Pref.showWindowTitleBar;
      // macOS 隐藏标题栏时改用 contentUnderTitleBar，保持窗口可拖动
      final useContentUnderTitleBar = Platform.isMacOS && !showTitleBar;
      window
        ..titleBarStyle = useContentUnderTitleBar || showTitleBar
            ? .normal
            : .hidden
        ..isWindowControlButtonsVisible = true
        ..bounds = calcWindowBounds()
        ..minimumSize = DeviceUtils.desktopMinSize
        ..isVisibleInTaskbar = true
        ..title = Constants.appName;
      if (useContentUnderTitleBar) window.setContentUnderTitleBar(true);
      if (Platform.isLinux) {
        // phosh 等 Wayland 手机/平板面板是 layer-shell；窗口若以全屏状态或
        // 全屏尺寸恢复会压在状态栏下面（GDK 不感知 exclusive zone，
        // workArea 拿不到面板高度）。① 退出误存的全屏态；② 恢复尺寸几乎
        // 覆盖整屏时改用 maximize，由合成器按面板排除区排版。
        if (window.isFullScreen) window.isFullScreen = false;
        final bounds = window.bounds;
        final displays = nativeapi.DisplayManager.instance.getAll();
        final display = displays.firstWhereOrNull(
          (d) => (d.position.toOffset() & d.size.toSize()).overlaps(
            Rect.fromLTWH(
              bounds.x,
              bounds.y,
              bounds.width,
              bounds.height,
            ),
          ),
        );
        if (display != null) {
          final size = display.size;
          if (bounds.width >= size.width * 0.99 &&
              bounds.height >= size.height * 0.99) {
            window.maximize();
          }
          // 软键盘避让：phosh/phoc 的 IME 不上报 viewInsets，靠把窗口缩到
          // 键盘上方来避让（实测 1013x540 → 1013x299）。若最小高度大于可用
          // 高度，合成器只能整体上移窗口 ⇒ 输入框落在键盘下面。
          // 因此按屏高把最小尺寸压到键盘最大占比之内（键盘实测约 38%）。
          if (size.height < DeviceUtils.desktopMinSize.height) {
            window.minimumSize = nativeapi.Size(
              width: size.width < DeviceUtils.desktopMinSize.width
                  ? size.width
                  : DeviceUtils.desktopMinSize.width,
              height: size.height * 0.55 < 320 ? 320 : size.height * 0.55,
            );
          }
        }
      }
      if (Pref.isWindowMaximized) window.maximize();
      void show([_]) => window
        ..focus()
        ..show();
      switch (WidgetsBinding.instance.schedulerPhase) {
        case .idle || .postFrameCallbacks:
          WidgetsBinding.instance.scheduleFrameCallback(show);
        case .transientCallbacks || .midFrameMicrotasks || .persistentCallbacks:
          WidgetsBinding.instance.addPostFrameCallback(show);
      }
    }
  }
}

KeyEventResult _onKeyEvent(KeyEvent event) {
  if (event is KeyDownEvent && event.logicalKey == .escape) {
    _onBack();
    return .handled;
  }
  return .ignored;
}

void _onBack() {
  if (SmartDialog.checkExist()) {
    SmartDialog.dismiss();
    return;
  }

  final route = Get.routing.route;
  if (route is GetPageRoute) {
    if (route.popDisposition == .doNotPop) {
      route.onPopInvokedWithResult(false, null);
      return;
    }
  }

  final navigator = Get.key.currentState!;
  if (navigator.canPop()) {
    navigator.pop();
  }
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  static ColorScheme? _light, _dark;

  static (ThemeData, ThemeData) getAllTheme() {
    final dynamicColor = _light != null && _dark != null && Pref.dynamicColor;

    final ColorScheme lightScheme, darkScheme;
    if (dynamicColor) {
      lightScheme = _light!;
      darkScheme = _dark!;
    } else {
      final customColor = Pref.customColor;
      final brandColor =
          colorThemeTypes.elementAtOrNull(customColor)?.color ??
          Color(customColor);
      final variant = Pref.schemeVariant;

      lightScheme = brandColor.asColorSchemeSeed(variant, .light);
      darkScheme = brandColor.asColorSchemeSeed(variant, .dark);
    }

    ThemeUtils.lightTheme = ThemeUtils.getThemeData(
      colorScheme: lightScheme,
      isDynamic: dynamicColor,
    );
    ThemeUtils.darkTheme = ThemeUtils.getThemeData(
      colorScheme: darkScheme,
      isDynamic: dynamicColor,
    );
    return (ThemeUtils.lightTheme, ThemeUtils.darkTheme);
  }

  @override
  Widget build(BuildContext context) {
    final (light, dark) = getAllTheme();
    return GetMaterialApp(
      title: Constants.appName,
      theme: light,
      darkTheme: dark,
      themeMode: ThemeUtils.themeMode = Pref.themeMode,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      locale: const Locale("zh", "CN"),
      fallbackLocale: const Locale("zh", "CN"),
      supportedLocales: const [Locale("zh", "CN"), Locale("en", "US")],
      initialRoute: '/',
      getPages: Routes.getPages,
      defaultTransition: Pref.pageTransition,
      builder: FlutterSmartDialog.init(
        toastBuilder: CustomToast.new,
        loadingBuilder: LoadingWidget.new,
        notifyStyle: const FlutterSmartNotifyStyle(
          warningBuilder: NotifyWarning.new,
        ),
        builder: _builder,
      ),
      navigatorObservers: [
        routeObserver,
        FlutterSmartDialog.observer,
      ],
      scrollBehavior: PlatformUtils.isDesktop
          ? const CustomScrollBehavior()
          : null,
    );
  }

  /// `defaultTextScale` 的读出口 clamp 区间（F3-12）。
  ///
  /// 偏好值可以直接被导入归档/手改 Hive 写成 0/负数/3.0，而它作用于**全站**
  /// `MediaQuery.textScaler`：0 让文字消失、3.0 让所有定宽行溢出。只在本读路径
  /// 收口，**不写回** Hive（设置页保存时才落盘）。
  static const double minTextScale = 0.8;
  static const double maxTextScale = 2.0;

  /// 把偏好字号缩放 clamp 到 `[minTextScale, maxTextScale]`（F3-12）。
  ///
  /// `TextScaler.linear` 对负数/NaN/Infinity 没有工作区间，故非法值直接回落 1.0
  /// （默认值），而不是夹到下限。
  ///
  /// Batch14：设置页滑块的 `min`/`max`、初值与保存也走这里，本方法与上面两个
  /// 常量因此是字号区间的**唯一来源**（原 `@visibleForTesting` 已去掉）。
  static double clampTextScale(double value) {
    if (!value.isFinite || value <= 0) return 1.0;
    return value.clamp(minTextScale, maxTextScale);
  }

  static Widget _builder(BuildContext context, Widget? child) =>
      buildContent(context, child);

  /// 内容层：全局 `MediaQuery` 变换 + 内容缩放下发。
  ///
  /// 缩放值经 [ValueListenableBuilder] 监听 [contentScale] —— 设置页改缩放后
  /// 走的是 `Get.appUpdate()`，那不会重建 `runApp(const MyApp())`，重建入口
  /// 只能靠这里（DESIGN-A-IMPL §5 R5）。
  @visibleForTesting
  static Widget buildContent(BuildContext context, Widget? child) {
    return ValueListenableBuilder<double>(
      valueListenable: contentScale,
      builder: (context, scale, _) {
        final content = MediaQuery(
          data: contentMediaQuery(
            MediaQuery.of(context),
            barPadding: systemBarPaddingHold.value,
            textScaler: TextScaler.linear(
              clampTextScale(Pref.defaultTextScale),
            ),
          ),
          child: ContentScaleScope(scale: scale, child: child!),
        );
        if (PlatformUtils.isDesktop) {
          return BackDetector(
            onBack: _onBack,
            child: content,
          );
        }
        return content;
      },
    );
  }

  /// `MyApp._builder` 的 MediaQuery 变换（方案 A）。
  ///
  /// 与已退役的缩放坐标系（`scaledMediaQuery` 的 `size / uiScale`）不同：
  /// `MediaQuery.size` 就是**硬件逻辑尺寸**，`uiScale` 不再进入任何布局约束。
  /// 界面缩放改由内容层（`ContentScaleScope` + `ContentScaler`）表达，
  /// 所以这里只覆盖全局 `textScaler` 与系统栏 `padding`。
  @visibleForTesting
  static MediaQueryData contentMediaQuery(
    MediaQueryData base, {
    EdgeInsets? barPadding,
    TextScaler? textScaler,
  }) {
    return base.copyWith(
      textScaler: textScaler,
      padding: barPadding ?? base.padding,
      viewPadding: barPadding ?? base.viewPadding,
    );
  }

  /// 历史缩放坐标系下的 MediaQuery 变换（F3-08），**已不在生产路径上**。
  ///
  /// 方案 A 之后 `_builder` 只用 [contentMediaQuery]；本函数保留**仅作测试夹具**
  /// （`b9_startup_padding_test`、`compact_mode_test`、`token_dynamic_card_test`
  /// 仍用它模拟「硬件宽 ÷ uiScale」的旧像素口径）。新夹具一律用
  /// `physicalSize = 硬件宽 × uiScale` / `dpr = uiScale` + [contentMediaQuery]，
  /// 否则泵的是生产里不存在的坐标系。
  @visibleForTesting
  static MediaQueryData scaledMediaQuery(
    MediaQueryData base,
    double uiScale, {
    EdgeInsets? barPadding,
    TextScaler? textScaler,
  }) {
    final padding = barPadding ?? base.padding;
    final viewPadding = barPadding ?? base.viewPadding;
    if (uiScale == 1.0) {
      return base.copyWith(
        textScaler: textScaler,
        padding: padding,
        viewPadding: viewPadding,
      );
    }
    return base.copyWith(
      textScaler: textScaler,
      size: base.size / uiScale,
      padding: padding / uiScale,
      viewInsets: base.viewInsets / uiScale,
      viewPadding: viewPadding / uiScale,
      devicePixelRatio: base.devicePixelRatio * uiScale,
    );
  }

  /// 重新拉取动态取色（壁纸/系统 palettes 变化后调用），并清掉启动时缓存。
  ///
  /// `initPlatformState` 有「已取到就提前返回」的守卫，动态取色关→开时若不先清
  /// 缓存，永远拿到旧 palette（THEME-DIAG §2.①）。
  static Future<bool> refreshDynamicPalette() {
    _light = null;
    _dark = null;
    return initPlatformState();
  }

  /// 生命周期 → 主题刷新的唯一入口：`resumed` 且动态取色开时重取 palette，
  /// **取到新 palette 才重建主题**（失败时 `initPlatformState` 已把 dynamicColor
  /// 设置写成 false，不必再重建）。判断与副作用全部从参数注入，单测不需要平台通道。
  static Future<void> onAppLifecycleState(
    AppLifecycleState state, {
    required bool Function() isDynamicColor,
    required Future<bool> Function() refreshPalette,
    required VoidCallback applyTheme,
  }) async {
    if (state != AppLifecycleState.resumed || !isDynamicColor()) {
      return;
    }
    if (await refreshPalette()) {
      applyTheme();
    }
  }

  /// from [DynamicColorBuilderState.initPlatformState]
  static Future<bool> initPlatformState() async {
    if (_light != null || _dark != null) return true;
    // Platform messages may fail, so we use a try/catch PlatformException.
    try {
      final colors = await DynamicColorPlugin.channel.invokeMethod(
        DynamicColorPlugin.methodName,
      );

      if (colors != null) {
        final corePalettes = CorePalettesExt.fromList(colors.toList());
        if (kDebugMode) {
          debugPrint('dynamic_color: Core palette detected.');
        }
        _light = corePalettes.toColorScheme();
        _dark = corePalettes.toColorScheme(brightness: Brightness.dark);
        return true;
      }
    } on PlatformException {
      if (kDebugMode) {
        debugPrint('dynamic_color: Failed to obtain core palette.');
      }
    }

    try {
      final Color? accentColor = await DynamicColorPlugin.getAccentColor();

      if (accentColor != null) {
        if (kDebugMode) {
          debugPrint('dynamic_color: Accent color detected.');
        }
        final variant = Pref.schemeVariant;
        _light = accentColor.asColorSchemeSeed(variant, .light);
        _dark = accentColor.asColorSchemeSeed(variant, .dark);
        return true;
      }
    } on PlatformException {
      if (kDebugMode) {
        debugPrint('dynamic_color: Failed to obtain accent color.');
      }
    }
    if (kDebugMode) {
      debugPrint('dynamic_color: Dynamic color not detected on this device.');
    }
    GStorage.setting.put(SettingBoxKey.dynamicColor, false);
    return false;
  }
}

class _CustomHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    // ..maxConnectionsPerHost = 32
    /// The default value is 15 seconds.
    //   ..idleTimeout = const Duration(seconds: 15);
    if (kDebugMode || Pref.badCertificateCallback) {
      client.badCertificateCallback = (cert, host, port) => true;
    }
    return client;
  }
}
