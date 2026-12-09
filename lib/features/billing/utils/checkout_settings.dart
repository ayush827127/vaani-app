import 'package:shared_preferences/shared_preferences.dart';

/// Feature settings for the redesigned checkout. Stored locally only.
class CheckoutSettings {
  CheckoutSettings._();

  /// "Pay & Print" is hidden until the shopkeeper turns it on (default off).
  static const payAndPrintKey = 'checkout_pay_and_print_enabled';

  static Future<bool> payAndPrintEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(payAndPrintKey) ?? false;
  }

  static Future<void> setPayAndPrintEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(payAndPrintKey, value);
  }
}
