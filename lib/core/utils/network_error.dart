import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Turns a raw network exception into a short, user-facing message.
///
/// The backend runs on a free-tier host that sleeps after ~15 minutes of
/// inactivity and can take up to ~50s to wake up on the next request — a
/// plain timeout there is routine, not a real failure, so it gets more
/// reassuring copy than a generic error.
String friendlyNetworkError(Object error) {
  if (isOfflineError(error)) {
    return "No internet connection - your bills and data are safe on this phone and will sync "
        "automatically once you're back online.";
  }
  if (error is TimeoutException) {
    return "The server is waking up — this can take up to a minute the first time. Please try again.";
  }
  if (error is FormatException || error is HttpException || error is http.ClientException) {
    // A response body mentioning "HTTPS port" is the signature of a TLS
    // termination error — something between the phone and the server
    // downgraded the HTTPS request to plain HTTP (seen with carrier data-saver
    // proxies and some device-level "smart network" features), not the app
    // server itself. That's a different fix (network settings) from a cold
    // start, so it gets its own message instead of the generic one below.
    if (error.toString().contains('HTTPS port')) {
      return "Your network seems to be altering secure connections — try switching to Wi-Fi, "
          "or turn off Data Saver / VPN / proxy on your phone, then try again.";
    }
    return "The server is still starting up — please try again in a few seconds.";
  }
  if (error is HandshakeException || error is TlsException) {
    return "Couldn't make a secure connection — check your network (or turn off VPN / proxy) and try again.";
  }
  // Dart `Error`s (StateError, ArgumentError, TypeError, ...) are programming
  // faults, never something to read out to a shop owner.
  if (error is Error) return 'Something went wrong. Please try again.';
  final message = error.toString();
  final plain = message.startsWith('Exception: ') ? message.substring(11) : message;
  // App code throws Exception('a sentence for the user') on purpose; anything
  // else (a database/plugin/runtime error with a class name, an OS error code
  // or a stack frame) is never shown - it goes to the device log instead.
  return _looksTechnical(plain) ? 'Something went wrong. Please try again.' : plain;
}

/// True when the failure is "this phone cannot reach the network at all" (no
/// Wi-Fi/data, airplane mode, DNS failure, refused/reset connection). The
/// package:http client wraps the underlying SocketException in a
/// ClientException whose text still names it, so both are recognised.
bool isOfflineError(Object error) {
  if (error is SocketException) return true;
  final text = error.toString();
  if (error is http.ClientException || error is OSError) {
    return text.contains('SocketException') ||
        text.contains('Failed host lookup') ||
        text.contains('Network is unreachable') ||
        text.contains('Connection refused') ||
        text.contains('Connection reset') ||
        text.contains('Connection closed') ||
        text.contains('No address associated');
  }
  return false;
}

final RegExp _technical = RegExp(
  r'(Exception|Error)\b|^#\d+\s|dart:|package:|OS Error|errno|SQLITE|\(code \d+',
);
bool _looksTechnical(String text) => _technical.hasMatch(text);

/// The raw exception's type and message, e.g.
/// "SocketException: Failed host lookup: '...' (OS Error: ...)" — shown
/// alongside [friendlyNetworkError] so a real connectivity problem (DNS
/// failure, TLS handshake, OS-level connect timeout, etc.) is visible and
/// reportable instead of hidden behind the friendly copy, which otherwise
/// looks identical whether the cause is "server asleep" (routine) or an
/// actual unreachable-host problem (not routine, needs investigating).
String technicalErrorDetail(Object error) => '${error.runtimeType}: $error';


/// What the UI may show under the friendly message: the raw detail in debug
/// builds only (QA-UX-ERR-01 - testers/devs still see it; shop owners never
/// see an exception name or a stack frame). The full error always reaches the
/// device log through debugPrint at the catch site. [debug] is injectable for
/// tests; it defaults to kDebugMode.
String? technicalDetailForUi(Object error, {String? frame, bool? debug}) {
  if (!(debug ?? kDebugMode)) return null;
  final detail = technicalErrorDetail(error);
  return frame == null ? detail : '$detail\n$frame';
}
