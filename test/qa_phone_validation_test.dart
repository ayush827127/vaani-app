import 'package:flutter_test/flutter_test.dart';
import 'package:vaani/core/utils/phone_validator.dart';

void main() {
  test('empty is allowed (phone optional)', () {
    expect(validateCustomerPhone(null), isNull);
    expect(validateCustomerPhone('  '), isNull);
  });
  test('valid Indian mobiles pass, with common prefixes/spacing', () {
    for (final v in ['9876543210', '6000000000', '+91 98765 43210', '919876543210', '09876543210', '98765-43210']) {
      expect(validateCustomerPhone(v), isNull, reason: v);
    }
  });
  test('invalid values are rejected', () {
    for (final v in ['12345', '1234567890', '5876543210', '98765432101', '987654321', 'abcdefghij', '98765x3210', '+91 1234567890', '0000000000']) {
      expect(validateCustomerPhone(v), isNotNull, reason: v);
    }
  });
}
