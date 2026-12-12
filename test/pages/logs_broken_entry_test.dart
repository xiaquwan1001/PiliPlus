import 'dart:io';

import 'package:piliplusplus/pages/setting/pages/logs.dart';
import 'package:piliplusplus/services/download/download_service.dart';
import 'package:piliplusplus/services/logger.dart';
import 'package:piliplusplus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

/// 日志页的「坏掉的下载元数据」计数出口（REVIEW-B7 P2-1，B7 T5 残余）。
///
/// 口径：`DownloadService.brokenEntryCount` > 0 时，日志页顶部出现一行
/// 「下载元数据损坏：N 条（已改名 .broken）」；= 0 时整行不出现（0 是常态，
/// 不做常态化提示）。`DownloadService` 未注册（单测环境）时按 0 处理，日志页
/// 其它功能不受影响、也不抛。
///
/// 取数时机是这里最关键的一条（REVIEW-L-t5ui P1）：`DownloadService` 由
/// `main.dart` 的 `lazyPut` 注册，`Get.isRegistered` 对「只注册未实例化」也返回
/// true，`Get.find` 会当场实例化并开始扫下载目录；`brokenEntryCount++` 在扫描的
/// await 之后，所以**同步读必然是 0**。页面必须等 `waitForInitialization` 再
/// `setState` —— 第 4 条用例（`lazyPut` + 异步扫描）专门卡这一点：删掉
/// `await service.waitForInitialization` 它必红。
///
/// 这里不起真的 `DownloadService`：它的扫描会走 path_provider + 磁盘。
/// 用子类覆盖 `initDownloadList()`（`onInit` 里唯一的扫描入口）替代。
class _InjectedDownloadService extends DownloadService {
  /// 计数已就绪的实例：扫描「早已完成」。
  @override
  void initDownloadList() => waitForInitialization = Future<void>.value();
}

/// 与真机同构：`lazyPut` 注册 → `Get.find` 才实例化 → 扫描异步完成才计数。
class _SlowScanDownloadService extends DownloadService {
  static const scanDelay = Duration(milliseconds: 20);
  static const foundBrokenEntries = 2;

  @override
  void initDownloadList() {
    waitForInitialization = _scan();
  }

  Future<void> _scan() async {
    await Future<void>.delayed(scanDelay);
    brokenEntryCount = foundBrokenEntries;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;
  late File logFile;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-logs-broken-');
    Hive.init(tempDir.path);
    GStorage.setting = await Hive.openBox<dynamic>('setting');
    GStorage.video = await Hive.openBox<dynamic>('video');
    GStorage.localCache = await Hive.openBox<dynamic>('localCache');
    // 日志页 initState 会读日志文件；注入空文件免得走 path_provider 插件。
    logFile = File('${tempDir.path}/.pili_logs.json')..writeAsStringSync('');
    LoggerUtils.setLogFileForTest(logFile);
  });

  tearDownAll(() async {
    LoggerUtils.setLogFileForTest(null);
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  tearDown(() {
    if (Get.isRegistered<DownloadService>()) {
      Get.delete<DownloadService>(force: true);
    }
  });

  Future<void> pumpLogsPage(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: LogsPage()));
    // 计数是 setState 之后才上屏的（等扫描 / 等微任务），多给两帧。
    await tester.pump();
    await tester.pump();
  }

  testWidgets('坏条目计数 3 => 日志页显示「3 条」', (tester) async {
    Get.put<DownloadService>(_InjectedDownloadService()..brokenEntryCount = 3);
    await pumpLogsPage(tester);
    expect(find.text('下载元数据损坏：3 条（已改名 .broken）'), findsOneWidget);
  });

  testWidgets('坏条目计数 0 => 不出现计数行（不误导成「有损坏」）', (tester) async {
    Get.put<DownloadService>(_InjectedDownloadService());
    await pumpLogsPage(tester);
    expect(find.textContaining('下载元数据损坏'), findsNothing);
  });

  testWidgets('DownloadService 未注册 => 页面正常渲染且不抛', (tester) async {
    await pumpLogsPage(tester);
    expect(tester.takeException(), isNull);
    expect(find.byType(LogsPage), findsOneWidget);
    expect(find.textContaining('下载元数据损坏'), findsNothing);
  });

  testWidgets('lazyPut 注册 + 扫描异步完成 => 页面在扫描完成后显示「2 条」', (tester) async {
    Get.lazyPut<DownloadService>(_SlowScanDownloadService.new);
    await tester.pumpWidget(const MaterialApp(home: LogsPage()));
    await tester.pump();
    // 扫描还没跑完：不能把「还没数出来」当成「没有坏条目」显示成别的数字，
    // 也不能显示任何计数行。
    expect(find.textContaining('下载元数据损坏'), findsNothing);
    await tester.pump(_SlowScanDownloadService.scanDelay);
    await tester.pump();
    expect(
      find.text(
        '下载元数据损坏：${_SlowScanDownloadService.foundBrokenEntries} 条'
        '（已改名 .broken）',
      ),
      findsOneWidget,
    );
  });

  test('lazyPut 未实例化时 Get.isRegistered 为 true，但计数要等扫描才非 0', () async {
    Get.lazyPut<DownloadService>(_SlowScanDownloadService.new);
    // 这正是不能同步读的原因：注册表里已经有 key，实例还没建。
    expect(Get.isRegistered<DownloadService>(), isTrue);
    final service = Get.find<DownloadService>();
    expect(service.brokenEntryCount, 0);
    await service.waitForInitialization;
    expect(
      service.brokenEntryCount,
      _SlowScanDownloadService.foundBrokenEntries,
    );
  });
}
