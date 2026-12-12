import 'package:piliplusplus/http/init.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Request.activateTask', () {
    test('runs the task once and keeps the activated flag', () async {
      var activated = false;
      var runs = 0;
      Future<void> run() => Request.activateTask(
        isActivated: () => activated,
        setActivated: (value) => activated = value,
        task: () async => runs++,
      );

      await run();
      await run();
      expect(activated, isTrue);
      expect(runs, 1);
    });

    test('rolls the flag back when the request fails', () async {
      var activated = false;
      var runs = 0;
      Future<void> run() => Request.activateTask(
        isActivated: () => activated,
        setActivated: (value) => activated = value,
        task: () async {
          runs++;
          throw StateError('network down');
        },
      );

      await run();
      expect(activated, isFalse, reason: '失败必须回滚，否则本进程不再重试');
      await run();
      expect(runs, 2, reason: '回滚后下次调用应重试');
    });
  });
}
