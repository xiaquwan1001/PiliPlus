import 'dart:async';

import 'package:piliplusplus/pages/login/controller.dart';
import 'package:flutter_test/flutter_test.dart';

/// 登录页四个入口（cookie/密码/短信/发码）共用的在途守卫回归：
/// 弱网双击时第二次点击必须在发请求之前就被丢弃，否则会跑两遍 `setAccount`
/// 并各弹一次 `Get.back()`（第二次 pop 掉登录页下面那一层）。
///
/// 阴性对照：删掉 `LoginSubmitGuard.run` 里的 `if (!inFlight.add(entry)) return;`
/// → 下面第一/第二个用例的请求次数断言立刻变红。
void main() {
  group('LoginSubmitGuard 同一入口双击', () {
    test('双击只发一次请求、只 setAccount 一次', () async {
      final guard = LoginSubmitGuard();
      final pending = Completer<void>();
      var requests = 0;
      var setAccounts = 0;

      // 与 controller 的接线同形：`submitGuard.run(entry, body)`。
      Future<void> submit() => guard.run(LoginSubmitEntry.smsCode, () async {
        requests++;
        await pending.future;
        setAccounts++;
      });

      final first = submit();
      final second = submit();

      expect(requests, 1, reason: '第二次点击不得再发登录请求');
      expect(guard.isInFlight(LoginSubmitEntry.smsCode), isTrue);

      pending.complete();
      await Future.wait([first, second]);

      expect(setAccounts, 1, reason: '并发两次成功只能写一次账号');
      expect(
        guard.isInFlight(LoginSubmitEntry.smsCode),
        isFalse,
        reason: '请求结束后必须释放，否则该入口此后永远点不动',
      );
    });

    test('不同入口互不阻塞：发码在途时登录仍可点', () async {
      final guard = LoginSubmitGuard();
      final pending = Completer<void>();
      var smsSend = 0;
      var login = 0;

      final sending = guard.run(
        LoginSubmitEntry.smsSendCode,
        () async {
          smsSend++;
          await pending.future;
        },
      );
      final loggingIn = guard.run(LoginSubmitEntry.password, () async {
        login++;
      });
      await loggingIn;

      expect(smsSend, 1);
      expect(login, 1, reason: '一条通道的在途不应挡住另一条');
      expect(guard.isInFlight(LoginSubmitEntry.smsSendCode), isTrue);

      pending.complete();
      await sending;
      expect(guard.isInFlight(LoginSubmitEntry.smsSendCode), isFalse);
    });

    test('失败/异常也必须释放守卫', () async {
      final guard = LoginSubmitGuard();

      await expectLater(
        guard.run(
          LoginSubmitEntry.cookie,
          () => Future<void>.error(StateError('boom')),
        ),
        throwsStateError,
      );
      expect(guard.isInFlight(LoginSubmitEntry.cookie), isFalse);

      var retried = 0;
      await guard.run(LoginSubmitEntry.cookie, () async {
        retried++;
      });
      expect(retried, 1, reason: '失败后用户重试必须能真正发出请求');
    });
  });
}
