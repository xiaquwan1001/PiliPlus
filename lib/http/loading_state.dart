import 'package:flutter/foundation.dart' show immutable, visibleForTesting;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';

/// Failure surfaced by [LoadingState.data].
///
/// [LoadingState.data] used to `throw this`, i.e. the state object itself, which
/// is not an [Exception]: callers could not `catch` it by type, [toString] was
/// the only way to tell cases apart, and nothing dismissed the loading mask, so
/// a failed request left a modal spinner on screen. [code] keeps the server code
/// (e.g. `-352`) available for pages that need to branch on it.
@immutable
class ApiException implements Exception {
  const ApiException(this.message, {this.code});

  final String? message;
  final int? code;

  /// Same fallback chain as the old `Error.toString()`, so callers that only
  /// had [toString] (e.g. `SmartDialog.showToast(res.toString())`) see the code
  /// when the server sent no message.
  @override
  String toString() => message ?? code?.toString() ?? '';
}

sealed class LoadingState<T> {
  const LoadingState();

  factory LoadingState.loading() => const Loading._internal();

  /// Dismisses the app-wide loading mask right before [data] throws.
  ///
  /// Swappable so a test can observe the dismissal without a widget tree; the
  /// default forwards to [SmartDialog.dismiss], which is a no-op when no mask is
  /// showing.
  @visibleForTesting
  static void Function() dismissLoadingMask = _dismissLoadingMask;

  static void _dismissLoadingMask() {
    SmartDialog.dismiss();
  }

  bool get isSuccess => this is Success<T>;

  T get data => switch (this) {
    Success(:final response) => response,
    Loading() => _failure(const ApiException('ApiException: loading')),
    // message 必须保持可空：`Error(null, code: 7)` 是可达形态，兜底到 code 不能是死代码。
    Error(:final errMsg, :final code) => _failure(
      ApiException(errMsg, code: code),
    ),
  };

  /// Payload of [Success], or `null` for every other state. Unlike [data] it
  /// never throws, which makes it usable on paths where losing the item is
  /// preferable to aborting the caller.
  T? get dataOrNull => switch (this) {
    Success(:final response) => response,
    _ => null,
  };

  Future<void> toast() => SmartDialog.showToast(toString());

  /// Dismisses the mask, then throws [e]. Returns [Never] so the switch arms in
  /// [data] stay single expressions.
  Never _failure(ApiException e) {
    dismissLoadingMask();
    throw e;
  }
}

class Loading extends LoadingState<Never> {
  const Loading._internal();

  @override
  String toString() {
    return 'ApiException: loading';
  }
}

@immutable
class Success<T> extends LoadingState<T> {
  final T response;
  const Success(this.response);

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other is Success<T>) {
      return response == other.response;
    }
    return false;
  }

  @override
  int get hashCode => response.hashCode;
}

@immutable
class Error extends LoadingState<Never> {
  final int? code;
  final String? errMsg;
  const Error(this.errMsg, {this.code});

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other is Error) {
      return errMsg == other.errMsg && code == other.code;
    }
    return false;
  }

  @override
  int get hashCode => Object.hash(errMsg, code);

  @override
  String toString() {
    return errMsg ?? code?.toString() ?? '';
  }
}
