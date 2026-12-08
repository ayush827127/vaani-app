import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:vaani/core/utils/network_error.dart';

/// P1 QA-UX-ERR-01: going offline must never show a raw exception or stack
/// trace. Real failure shapes come from dart:io and package:http.
void main() {
  final offline = <Object>[
    const SocketException("Failed host lookup: 'api.example.com' (OS Error: No address associated with hostname, errno = 7)"),
    http.ClientException(
        "SocketException: Failed host lookup: 'api.example.com' (OS Error: No address associated with hostname, errno = 7), uri=https://api.example.com/api/shop/sync"),
    http.ClientException('SocketException: Connection refused (OS Error: Connection refused, errno = 111)'),
    http.ClientException('Connection closed before full header was received'),
    http.ClientException('SocketException: Network is unreachable (OS Error: Network is unreachable, errno = 101)'),
  ];

  const techMarkers = ['Exception', 'errno', 'OS Error', 'dart:', 'package:', '#0', 'ClientException', 'uri='];

  void expectClean(String message) {
    for (final m in techMarkers) {
      expect(message, isNot(contains(m)), reason: 'user-facing text leaked "$m": $message');
    }
    expect(message.trim(), isNotEmpty);
  }

  test('every offline shape is recognised and gets the same reassuring, non-technical message', () {
    for (final e in offline) {
      expect(isOfflineError(e), isTrue, reason: '$e');
      final msg = friendlyNetworkError(e);
      expectClean(msg);
      expect(msg.toLowerCase(), contains('no internet'));
      expect(msg.toLowerCase(), contains('safe')); // tells the owner their data is not lost
    }
  });

  test('QA-UX-ERR-01 repro: the exact raw text the audit screenshot showed is no longer displayed', () {
    final e = http.ClientException(
        "SocketException: Failed host lookup: 'vaani.example' (OS Error: No address associated with hostname, errno = 7)");
    expectClean(friendlyNetworkError(e));
  });

  test('timeouts and server-side hiccups keep their own wording, also clean', () {
    expect(isOfflineError(TimeoutException('x')), isFalse);
    expect(friendlyNetworkError(TimeoutException('x')), contains('waking up'));
    expectClean(friendlyNetworkError(const FormatException('Unexpected character')));
    expectClean(friendlyNetworkError(const HttpException('bad')));
    expectClean(friendlyNetworkError(const HandshakeException('CERTIFICATE_VERIFY_FAILED')));
  });

  test('unknown technical errors collapse to a generic line; deliberate user-facing Exception text passes through', () {
    expect(friendlyNetworkError(StateError('Bad state: no element')), 'Something went wrong. Please try again.');
    expect(friendlyNetworkError(ArgumentError('x')), 'Something went wrong. Please try again.');
    expect(friendlyNetworkError(Exception("SqfliteDatabaseException: no such table (code 1 SQLITE_ERROR)")),
        'Something went wrong. Please try again.');
    expect(friendlyNetworkError(Exception('This phone number is already registered to another shop')),
        'This phone number is already registered to another shop');
    expect(friendlyNetworkError(Exception('Your session expired')), 'Your session expired');
  });

  test('technical detail is only offered in debug builds', () {
    final e = http.ClientException('SocketException: Failed host lookup');
    expect(technicalDetailForUi(e, frame: '#0 foo', debug: false), isNull);
    expect(technicalDetailForUi(e, debug: false), isNull);
    final dbg = technicalDetailForUi(e, frame: '#0 foo', debug: true)!;
    expect(dbg, contains('ClientException'));
    expect(dbg, contains('#0 foo'));
  });

  // Device finding: Manage Members showed the raw ClientException (host, port,
  // URL) when the backend was unreachable.
  test('Manage Members refused-connection error (as seen on device) is friendly and leaks nothing', () {
    final e = http.ClientException(
        'ClientException with SocketException: Connection refused (OS Error: Connection refused, errno = 111), '
        'address = 127.0.0.1, port = 44526, uri=http://127.0.0.1:4100/api/shop/members');
    final msg = friendlyNetworkError(e);
    expect(msg, contains('No internet connection'));
    for (final leak in ['127.0.0.1', 'errno', 'SocketException', '/api/', 'port']) {
      expect(msg, isNot(contains(leak)));
    }
  });
}
