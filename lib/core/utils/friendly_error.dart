import 'dart:async';
import '../../l10n/generated/app_localizations.dart';

/// Turns any thrown object into a short, plain-language message for the user.
///
/// UI/UX redesign (UX-010 / UX-038): screens must never show raw exception
/// text such as "NotLinkedToBackendException" or a stack-trace fragment. The
/// original error should still be logged by the caller (`debugPrint`) for
/// diagnostics; only this friendly text is displayed. Matching is by type
/// name / message so this file needs no extra imports or dependencies.
String friendlyErrorMessage(AppLocalizations l10n, Object? error) {
  if (error == null) return l10n.errGeneric;
  if (error is TimeoutException) return l10n.errTimeout;
  final type = error.runtimeType.toString();
  final text = error.toString();
  if (type.contains('NotLinkedToBackend')) return l10n.errNotLinked;
  if (type.contains('SocketException') ||
      type.contains('HandshakeException') ||
      type.contains('ClientException') ||
      text.contains('SocketException') ||
      text.contains('Failed host lookup') ||
      text.contains('Network is unreachable') ||
      text.contains('Connection refused') ||
      text.contains('Connection reset')) {
    return l10n.errNetwork;
  }
  if (type.contains('Timeout') || text.contains('TimeoutException')) {
    return l10n.errTimeout;
  }
  if (text.contains('500') && text.contains('Server') ||
      text.contains('status code of 5') ||
      text.contains('Internal Server Error')) {
    return l10n.errServer;
  }
  return l10n.errGeneric;
}
