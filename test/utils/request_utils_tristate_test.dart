import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/models/dynamics/result.dart';
import 'package:piliplusplus/utils/request_utils.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final item = DynamicItemModel.fromJson(<String, dynamic>{});

  group('dynCheckOutcome', () {
    test('success with a dynamic is visible', () {
      expect(
        RequestUtils.dynCheckOutcome(Success<DynamicItemModel?>(item)),
        DynCheckOutcome.visible,
      );
    });

    test('success without a dynamic is its own state, not a failure', () {
      // 二值化（把 emptyResult 折进 failed）会在这里变红：接口成功但没返回动态，
      // 语义上是「审核中/未同步」，不是「被 shadow ban」。
      const LoadingState<DynamicItemModel?> empty = Success<DynamicItemModel?>(
        null,
      );
      expect(RequestUtils.dynCheckOutcome(empty), DynCheckOutcome.emptyResult);
      expect(
        RequestUtils.dynCheckOutcome(empty),
        isNot(DynCheckOutcome.failed),
      );
    });

    test('risk-control and generic errors are both failures', () {
      expect(
        RequestUtils.dynCheckOutcome(const Error('风控校验失败', code: -352)),
        DynCheckOutcome.failed,
      );
      expect(
        RequestUtils.dynCheckOutcome(const Error('网络异常')),
        DynCheckOutcome.failed,
      );
      expect(
        RequestUtils.dynCheckOutcome(LoadingState<DynamicItemModel?>.loading()),
        DynCheckOutcome.failed,
      );
    });
  });

  group('dynCheckMessage', () {
    test('visible keeps the healthy copy', () {
      expect(
        RequestUtils.dynCheckMessage(DynCheckOutcome.visible),
        contains('动态正常'),
      );
    });

    test('empty result never claims a shadow ban', () {
      final text = RequestUtils.dynCheckMessage(DynCheckOutcome.emptyResult);
      expect(text, isNot(contains('shadow ban')));
      expect(text, contains('审核'));
    });

    test('only the -352 failure is reported as a shadow ban', () {
      expect(
        RequestUtils.dynCheckMessage(DynCheckOutcome.failed, code: -352),
        contains('shadow ban'),
      );
      final generic = RequestUtils.dynCheckMessage(
        DynCheckOutcome.failed,
        code: -1,
      );
      expect(generic, isNot(contains('shadow ban')));
      expect(generic, contains('-1'));
    });

    test('a failure without a code still reads as a retry prompt', () {
      expect(
        RequestUtils.dynCheckMessage(DynCheckOutcome.failed),
        contains('稍后重试'),
      );
    });
  });

  group('dynCheckNeedsAppeal', () {
    test('only the risk-control failure offers the appeal entry', () {
      expect(
        RequestUtils.dynCheckNeedsAppeal(DynCheckOutcome.failed, code: -352),
        isTrue,
      );
      expect(
        RequestUtils.dynCheckNeedsAppeal(DynCheckOutcome.failed, code: -1),
        isFalse,
      );
      expect(
        RequestUtils.dynCheckNeedsAppeal(DynCheckOutcome.failed),
        isFalse,
      );
      // 旧实现按 `!isSuccess` 出申诉按钮，空结果会得到「被 shadow ban」+ 申诉。
      expect(
        RequestUtils.dynCheckNeedsAppeal(DynCheckOutcome.emptyResult),
        isFalse,
      );
      expect(
        RequestUtils.dynCheckNeedsAppeal(DynCheckOutcome.visible),
        isFalse,
      );
    });
  });
}
