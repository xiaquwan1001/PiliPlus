import 'package:piliplusplus/pages/video/reply_reply/controller.dart';
import 'package:flutter_test/flutter_test.dart';

/// P1-4 回归：楼中楼“加载全部回复”失败后必须指数退避且有上限，
/// 不得回到每 300ms 一次、直到离页才停的无限重试风暴。
///
/// 阴性对照：把 `delayForFailure` 改成固定返回 `stepDelay`（无退避、无上限），
/// “严格递增”与“超过上限返回 null”两条断言立即变红。
void main() {
  group('ReplyRetryPolicy 退避序列', () {
    test('连续失败 1..maxAttempts 的等待时间严格递增', () {
      Duration? previous;
      for (var attempt = 1;
          attempt <= ReplyRetryPolicy.maxAttempts;
          attempt++) {
        final delay = ReplyRetryPolicy.delayForFailure(attempt);
        expect(delay, isNotNull, reason: '第 $attempt 次失败必须给出退避时长');
        expect(
          delay!,
          greaterThanOrEqualTo(ReplyRetryPolicy.stepDelay),
          reason: '退避不得短于首轮间隔',
        );
        if (previous != null) {
          expect(
            delay,
            greaterThan(previous),
            reason: '第 $attempt 次失败必须比上一次等得更久（指数退避）',
          );
        }
        previous = delay;
      }
    });

    test('超过上限返回 null（最终停止自动重排而不是无限重试）', () {
      expect(
        ReplyRetryPolicy.maxAttempts,
        inInclusiveRange(3, 5),
        reason: '上限应是 3~5 次，既能自愈又不放大风控',
      );
      expect(ReplyRetryPolicy.delayForFailure(ReplyRetryPolicy.maxAttempts + 1), isNull);
      expect(ReplyRetryPolicy.delayForFailure(0), isNull);
    });
  });
}
