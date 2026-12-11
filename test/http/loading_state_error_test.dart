import 'package:PiliPlus/http/loading_state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Every case here reads `LoadingState.data` on a non-Success state, which is
  // exactly the path that used to `throw this` (a non-Exception) with no
  // dismissal of the loading mask.
  late List<String> dismissals;

  setUp(() {
    dismissals = <String>[];
    LoadingState.dismissLoadingMask = () => dismissals.add('dismiss');
  });

  group('LoadingState.data on a failed state', () {
    test('throws ApiException, not the state object itself', () {
      const state = Error('请求失败');
      expect(() => state.data, throwsA(isA<ApiException>()));
      expect(() => state.data, throwsA(isNot(isA<LoadingState<Never>>())));
    });

    test('keeps the server code so pages can branch on it', () {
      const state = Error('风控校验失败', code: -352);
      expect(
        () => state.data,
        throwsA(
          isA<ApiException>()
              .having((e) => e.code, 'code', -352)
              .having((e) => e.message, 'message', '风控校验失败'),
        ),
      );
    });

    test('loading state reports itself as an ApiException too', () {
      final state = LoadingState<int>.loading();
      expect(
        () => state.data,
        throwsA(
          isA<ApiException>().having(
            (e) => e.message,
            'message',
            'ApiException: loading',
          ),
        ),
      );
    });

    test('dismisses the loading mask before throwing', () {
      const state = Error('请求失败');
      expect(() => state.data, throwsA(isA<ApiException>()));
      // Negative control: deleting the `dismissLoadingMask()` call inside
      // `_failure` leaves this list empty and fails the assertion.
      expect(dismissals, ['dismiss']);
    });

    test('dismisses on the loading state as well', () {
      final state = LoadingState<int>.loading();
      expect(() => state.data, throwsA(isA<ApiException>()));
      expect(dismissals, ['dismiss']);
    });

    test('does not dismiss or throw when the state carries data', () {
      const state = Success<int>(7);
      expect(state.data, 7);
      expect(dismissals, isEmpty);
    });
  });

  group('LoadingState.dataOrNull', () {
    test('returns the payload of Success', () {
      expect(const Success<int>(7).dataOrNull, 7);
    });

    test('returns null without dismissing for failed states', () {
      expect(const Error('请求失败').dataOrNull, isNull);
      expect(LoadingState<int>.loading().dataOrNull, isNull);
      expect(dismissals, isEmpty);
    });

    test('success with a null payload stays distinguishable from failure', () {
      const LoadingState<int?> success = Success<int?>(null);
      expect(success.isSuccess, isTrue);
      expect(success.dataOrNull, isNull);
      expect(const Error('请求失败').isSuccess, isFalse);
    });
  });
}
