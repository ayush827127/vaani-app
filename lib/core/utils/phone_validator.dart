/// Customer phone validation (QA-CUS-01). The field is optional; when given it
/// must be a 10-digit Indian mobile number (starts 6-9). Spaces/dashes are
/// tolerated and a +91 / 91 / leading-0 prefix is unwrapped by callers via
/// cleanContactPhoneNumber before saving.
const String kInvalidPhoneMessage = 'Enter a valid 10-digit mobile number';

/// Returns null when [raw] is empty or valid, else a short error message.
String? validateCustomerPhone(String? raw) {
  final v = (raw ?? '').trim();
  if (v.isEmpty) return null;
  if (RegExp(r'[^0-9\s\-+]').hasMatch(v)) return kInvalidPhoneMessage;
  final digits = v.replaceAll(RegExp(r'\D'), '');
  var n = digits;
  if (n.length == 12 && n.startsWith('91')) n = n.substring(2);
  if (n.length == 11 && n.startsWith('0')) n = n.substring(1);
  return RegExp(r'^[6-9]\d{9}$').hasMatch(n) ? null : kInvalidPhoneMessage;
}
