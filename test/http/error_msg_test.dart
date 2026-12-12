import 'package:piliplusplus/http/error_msg.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('risk-control and auth codes have readable messages', () {
    expect(errorMsg[-352], '风控校验失败，请检查登录状态');
    for (final code in [-412, -509, -601, -101, -10403]) {
      expect(errorMsg[code], isNotNull, reason: '$code');
      expect(errorMsg[code], isNotEmpty, reason: '$code');
    }
  });

  group('errorMessage', () {
    test('covers throttling codes and 5xx statuses', () {
      expect(errorMessage(429), contains('频繁'));
      expect(errorMessage(-429), contains('频繁'));
      expect(errorMessage(412), contains('风控'));
      expect(errorMessage(-412), contains('风控'));
      for (final status in [500, 502, 503, 504, 599]) {
        expect(errorMessage(status), contains('$status'), reason: '$status');
      }
    });

    test('unknown codes fall back to null', () {
      for (final code in [null, 0, 200, 404, 600]) {
        expect(errorMessage(code), isNull, reason: '$code');
      }
    });
  });

}
