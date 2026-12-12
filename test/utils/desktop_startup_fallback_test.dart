import 'package:piliplusplus/main.dart' show runStartupSteps;
import 'package:piliplusplus/utils/desktop/window_controller.dart'
    show WindowCloseAction, windowCloseAction;
import 'package:flutter_test/flutter_test.dart';

/// 启动链与桌面托盘两条「失败即不可达」路径（Batch4 F3-01、F3-03）。
///
/// 两者都是纯决策/编排：不碰窗口、平台通道或 Hive，可直接跑。
///
/// 阴性对照（改回旧实现 → 本文件变红）：
/// - `runStartupSteps` 去掉 `try/catch`（恢复 `Future.wait([...裸调用])`）：
///   第一/二组红（异常冒出去，`runApp` 等价物不会被调用）；
/// - `windowCloseAction` 改成 `minimizeOnExit` 单独决定（恢复 `showTrayIcon`
///   判断的旧语义）：第三组「托盘不可用却隐藏」红。
void main() {
  group('启动步骤失败不阻断后续（F3-01）', () {
    test('路径/临时目录/缓存/字体任一失败后，runApp 等价物仍被调用', () async {
      final executed = <String>[];
      final failed = <String>[];

      await runStartupSteps(
        [
          (
            name: 'appPath',
            run: () async => throw StateError('MissingPlatformDirectoryException'),
          ),
          (name: 'tmpPath', run: () async => executed.add('tmpPath')),
          (name: 'imageCache', run: () async => executed.add('imageCache')),
          (name: 'font', run: () async => executed.add('font')),
          (name: 'runApp', run: () async => executed.add('runApp')),
          (name: 'windowShow', run: () async => executed.add('windowShow')),
        ],
        onError: (step, error, stack) => failed.add(step.name),
      );

      expect(failed, ['appPath']);
      expect(executed, containsAll(['tmpPath', 'imageCache', 'font']));
      expect(executed, contains('runApp'));
      expect(executed, contains('windowShow'));
    });

    test('同步抛出也算失败，且多个失败步骤全部记录、一个都不漏执行', () async {
      final executed = <String>[];
      final failed = <String>[];

      await runStartupSteps(
        [
          (name: 'downPath', run: () => throw StateError('no download dir')),
          (name: 'tmpPath', run: () async => executed.add('tmpPath')),
          (name: 'cacheManager', run: () => throw StateError('cache boom')),
          (name: 'runApp', run: () async => executed.add('runApp')),
        ],
        onError: (step, error, stack) => failed.add(step.name),
      );

      expect(failed, ['downPath', 'cacheManager']);
      expect(executed, contains('tmpPath'));
      expect(executed, contains('runApp'));
    });

    test('未注入 onError 时也不往外抛（否则 main() 以错误完成）', () async {
      await expectLater(
        runStartupSteps([
          (name: 'tmpPath', run: () async => throw StateError('boom')),
        ]),
        completes,
      );
    });
  });

  group('关闭窗口的落点（F3-03）', () {
    test('托盘不可用 ⇒ 直接退出，绝不隐藏', () {
      // minimizeOnExit 默认为 true：旧实现「窗口藏了、托盘没有」用户只能 pkill。
      expect(
        windowCloseAction(trayAvailable: false, minimizeOnExit: true),
        WindowCloseAction.close,
      );
      expect(
        windowCloseAction(trayAvailable: false, minimizeOnExit: false),
        WindowCloseAction.close,
      );
    });

    test('托盘可用 + 关闭即隐藏 ⇒ 隐藏', () {
      expect(
        windowCloseAction(trayAvailable: true, minimizeOnExit: true),
        WindowCloseAction.hide,
      );
    });

    test('托盘可用但关掉「关闭即隐藏」⇒ 退出', () {
      expect(
        windowCloseAction(trayAvailable: true, minimizeOnExit: false),
        WindowCloseAction.close,
      );
    });
  });
}
