import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/utils/constants.dart';
import '../../subscription/models/usage_stat.dart';
import '../models/member.dart';
import '../models/invitation.dart';
import '../models/membership.dart';
import '../services/member_api_client.dart';

/// What checkForPendingInvitations found for a phone with no local shop and
/// no legacy cloud shop — everything the login screen needs to decide
/// between "genuinely new" (/setup), "one pending invite" (/join-business),
/// or "already belongs to 2+ businesses" (/select-business).
class PendingInvitationsCheck {
  final List<Invitation> invitations;
  final List<Membership> memberships;
  const PendingInvitationsCheck({required this.invitations, required this.memberships});
  static const empty = PendingInvitationsCheck(invitations: [], memberships: []);
}

/// Thrown by every pass-through method below when no user session has ever
/// been cached — there's no way to silently recover this outside the login
/// flow, since /api/user/auth/login requires a fresh OTP (the same
/// limitation SubscriptionRepository already documents for its own token).
class NoUserSessionException implements Exception {
  const NoUserSessionException();
  @override
  String toString() => 'Log out and log back in to enable this';
}

class MemberRepository {
  final MemberApiClient _client;
  MemberRepository(this._client);

  Future<void> _cacheSession(String token, String? activeShopId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(AppConstants.keyUserBackendToken, token);
    if (activeShopId != null) {
      await prefs.setString(AppConstants.keyActiveShopId, activeShopId);
    } else {
      await prefs.remove(AppConstants.keyActiveShopId);
    }
  }

  /// Best-effort — called right after the existing legacy login already
  /// succeeded, reusing the same otpToken (both /api/shop/auth/login and
  /// /api/user/auth/login accept the same generic requireOtpVerified check).
  /// Never throws: a failure here must never block or surface an error
  /// during the existing login flow, exactly like
  /// SubscriptionRepository.refreshStatus's own "silently no-ops" pattern.
  // One /api/user/auth/login per OTP token. The server treats an otpToken as
  // single-use per endpoint (replay protection), and the login screen needs
  // the user session from two places - so they share the one call (and its
  // result) instead of each calling the endpoint. A failed attempt is not
  // cached, so a later retry still works (the server hands the use back).
  String? _loginToken;
  Future<UserAuthResult>? _loginFuture;

  Future<UserAuthResult> _loginAsUserOnce(String phone, String otpToken) {
    if (_loginToken == otpToken && _loginFuture != null) return _loginFuture!;
    _loginToken = otpToken;
    final f = _client.loginAsUser(phone, otpToken);
    _loginFuture = f;
    f.then<void>((_) {}, onError: (Object _) {
      if (identical(_loginFuture, f)) {
        _loginToken = null;
        _loginFuture = null;
      }
    });
    return f;
  }

  Future<void> ensureUserSession(String phone, String otpToken) async {
    try {
      final result = await _loginAsUserOnce(phone, otpToken);
      await _cacheSession(result.token, result.activeShopId);
    } catch (e) {
      debugPrint('[MemberRepository] ensureUserSession failed (non-fatal): $e');
    }
  }

  /// Same login call as [ensureUserSession], but for the login screen's
  /// "no local shop, no cloud shop" branch — also checks for pending
  /// invitations and existing active memberships before that branch assumes
  /// "genuinely new, go create a shop". Returns [PendingInvitationsCheck.empty]
  /// (never throws) on any failure, so the caller can simply fall through to
  /// today's existing behavior.
  Future<PendingInvitationsCheck> checkForPendingInvitations(String phone, String otpToken) async {
    try {
      final result = await _loginAsUserOnce(phone, otpToken);
      await _cacheSession(result.token, result.activeShopId);
      final invitations = await _client.listMyInvitations(result.token);
      final memberships = result.memberships.map(Membership.fromJson).toList();
      return PendingInvitationsCheck(invitations: invitations, memberships: memberships);
    } catch (e) {
      debugPrint('[MemberRepository] checkForPendingInvitations failed (non-fatal): $e');
      return PendingInvitationsCheck.empty;
    }
  }

  Future<bool> hasUserSession() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(AppConstants.keyUserBackendToken);
    return token != null && token.isNotEmpty;
  }

  Future<String> _requireToken() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(AppConstants.keyUserBackendToken);
    if (token == null || token.isEmpty) throw const NoUserSessionException();
    return token;
  }

  /// Runs [call] with the cached user token. If the server answers "No
  /// business selected" (a token minted before the shop existed or before a
  /// membership was accepted - QA-STAFF-01), the session is healed ONCE
  /// without a new OTP: ask the server which businesses this user belongs to,
  /// select the right one, cache the fresh token and retry.
  Future<T> _authed<T>(Future<T> Function(String token) call) async {
    final token = await _requireToken();
    try {
      return await call(token);
    } on MemberApiException catch (e) {
      if (!isNoBusinessSelected(e)) rethrow;
      final healed = await _healSession(token);
      if (healed == null) {
        throw const MemberApiException(
            'We could not find your business on this account. Log out and log back in, then try again.', 404);
      }
      return call(healed);
    }
  }

  /// True for the server's "no active business on this token" answer.
  @visibleForTesting
  static bool isNoBusinessSelected(MemberApiException e) =>
      e.statusCode == 404 && e.message.toLowerCase().contains('no business selected');

  Future<String?> _healSession(String token) async {
    final memberships = await _client.listMyMemberships(token);
    if (memberships.isEmpty) return null;
    final prefs = await SharedPreferences.getInstance();
    final preferred = prefs.getString(AppConstants.keyActiveShopId);
    Map<String, dynamic>? pick;
    if (preferred != null) {
      for (final m in memberships) {
        if (m['shopId'] == preferred) pick = m;
      }
    }
    // Only guess when there is exactly one business; with several, the user
    // must choose on the business picker (never silently act on the wrong one).
    pick ??= memberships.length == 1 ? memberships.first : null;
    if (pick == null) return null;
    final shopId = pick['shopId'] as String;
    final fresh = await _client.selectShop(token, shopId);
    await _cacheSession(fresh, shopId);
    return fresh;
  }

  Future<List<Member>> listMembers() => _authed(_client.listMembers);

  Future<UsageStat> getStaffQuota() => _authed(_client.getStaffQuota);

  Future<void> inviteMember(String phone, String role) =>
      _authed((t) => _client.inviteMember(t, phone, role));

  Future<void> revokeInvite(String invitationId) => _authed((t) => _client.revokeInvite(t, invitationId));

  Future<void> changeRole(String shopUserId, String role) =>
      _authed((t) => _client.changeRole(t, shopUserId, role));

  Future<void> removeMember(String shopUserId) => _authed((t) => _client.removeMember(t, shopUserId));

  Future<void> leaveShop() => _authed(_client.leaveShop);

  Future<List<Invitation>> listMyInvitations() async => _client.listMyInvitations(await _requireToken());

  Future<AcceptedMembership> acceptInvitation(String invitationId) async =>
      _client.acceptInvitation(await _requireToken(), invitationId);

  Future<void> rejectInvitation(String invitationId) async =>
      _client.rejectInvitation(await _requireToken(), invitationId);

  /// Caches the fresh token this returns as the new active session — see
  /// MemberApiClient.selectShop's doc comment for why a new token is needed
  /// after accepting an invitation.
  Future<void> selectShopAndRefresh(String shopId) async {
    final token = await _client.selectShop(await _requireToken(), shopId);
    await _cacheSession(token, shopId);
  }
}
