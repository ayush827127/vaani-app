import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vaani/core/utils/constants.dart';
import 'package:vaani/features/members/models/member.dart';
import 'package:vaani/features/members/models/invitation.dart';
import 'package:vaani/features/members/repositories/member_repository.dart';
import 'package:vaani/features/members/services/member_api_client.dart';
import 'package:vaani/features/subscription/models/usage_stat.dart';

/// A hand-rolled fake rather than a mocking package (none is used elsewhere
/// in this codebase's tests) — implements every method MemberRepository
/// actually calls, scripted per test via the fields below.
class _FakeMemberApiClient implements MemberApiClient {
  UserAuthResult? loginResult;
  Object? loginError;
  List<Member> members = const [];
  List<Invitation> invitations = const [];
  AcceptedMembership? acceptResult;
  String selectShopTokenReturned = 'refreshed-token';
  UsageStat staffQuota = const UsageStat(used: 0, limit: null, unlimited: true);

  @override
  Future<UserAuthResult> loginAsUser(String phone, String otpToken) async {
    if (loginError != null) throw loginError!;
    return loginResult!;
  }

  /// QA-STAFF-01: while true, every members call fails the way the server does
  /// for a token that carries no business - until selectShop is called.
  bool noBusinessUntilSelected = false;
  List<Map<String, dynamic>> myMemberships = const [];
  int selectShopCalls = 0;
  String? selectedShopId;
  final List<String> tokensSeen = [];

  void _guard(String token) {
    tokensSeen.add(token);
    if (noBusinessUntilSelected && token != selectShopTokenReturned) {
      throw const MemberApiException('No business selected — call select-shop first', 404);
    }
  }

  @override
  Future<List<Map<String, dynamic>>> listMyMemberships(String token) async => myMemberships;

  @override
  Future<List<Member>> listMembers(String token) async {
    _guard(token);
    return members;
  }

  @override
  Future<UsageStat> getStaffQuota(String token) async {
    _guard(token);
    return staffQuota;
  }

  @override
  Future<void> inviteMember(String token, String phone, String role) async {}
  @override
  Future<void> revokeInvite(String token, String invitationId) async {}
  @override
  Future<void> changeRole(String token, String shopUserId, String role) async {}
  @override
  Future<void> removeMember(String token, String shopUserId) async {}
  @override
  Future<void> leaveShop(String token) async {}

  @override
  Future<List<Invitation>> listMyInvitations(String token) async => invitations;

  @override
  Future<AcceptedMembership> acceptInvitation(String token, String invitationId) async => acceptResult!;

  @override
  Future<void> rejectInvitation(String token, String invitationId) async {}

  @override
  Future<String> selectShop(String token, String shopId) async {
    selectShopCalls++;
    selectedShopId = shopId;
    return selectShopTokenReturned;
  }
}

void main() {
  late _FakeMemberApiClient fakeClient;
  late MemberRepository repo;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    fakeClient = _FakeMemberApiClient();
    repo = MemberRepository(fakeClient);
  });

  test('ensureUserSession caches the token and activeShopId on success', () async {
    fakeClient.loginResult =
        const UserAuthResult(token: 'user-token-1', activeShopId: 'shop-1', memberships: []);

    await repo.ensureUserSession('9876543210', 'otp-token');

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(AppConstants.keyUserBackendToken), 'user-token-1');
    expect(prefs.getString(AppConstants.keyActiveShopId), 'shop-1');
    expect(await repo.hasUserSession(), isTrue);
  });

  test('ensureUserSession never throws, even when the API call fails', () async {
    fakeClient.loginError = Exception('network down');

    await expectLater(repo.ensureUserSession('9876543210', 'otp-token'), completes);
    expect(await repo.hasUserSession(), isFalse);
  });

  test('with no cached session, every pass-through method throws NoUserSessionException', () async {
    await expectLater(repo.listMembers(), throwsA(isA<NoUserSessionException>()));
    await expectLater(repo.inviteMember('9876543210', 'CASHIER'), throwsA(isA<NoUserSessionException>()));
    await expectLater(repo.leaveShop(), throwsA(isA<NoUserSessionException>()));
  });

  test('once a session is cached, listMembers uses it against the client', () async {
    fakeClient.loginResult =
        const UserAuthResult(token: 'user-token-1', activeShopId: 'shop-1', memberships: []);
    fakeClient.members = const [
      Member(shopUserId: 'su-1', userId: 'user-1', name: 'Ravi', phone: '9999900001', role: 'OWNER'),
    ];
    await repo.ensureUserSession('9876543210', 'otp-token');

    final members = await repo.listMembers();
    expect(members, hasLength(1));
    expect(members.single.name, 'Ravi');
  });

  test('getStaffQuota uses the cached session against the client', () async {
    fakeClient.loginResult =
        const UserAuthResult(token: 'user-token-1', activeShopId: 'shop-1', memberships: []);
    fakeClient.staffQuota = const UsageStat(used: 0, limit: 0, unlimited: false);
    await repo.ensureUserSession('9876543210', 'otp-token');

    final quota = await repo.getStaffQuota();
    expect(quota.limit, 0);
    expect(quota.unlimited, isFalse);
  });

  test('checkForPendingInvitations caches the session and returns the invitation list', () async {
    fakeClient.loginResult =
        const UserAuthResult(token: 'user-token-1', activeShopId: null, memberships: []);
    fakeClient.invitations = const [
      Invitation(id: 'inv-1', shopId: 'shop-1', shopName: 'ABC Store', role: 'CASHIER'),
    ];

    final check = await repo.checkForPendingInvitations('9876543210', 'otp-token');

    expect(check.invitations, hasLength(1));
    expect(check.memberships, isEmpty);
    expect(await repo.hasUserSession(), isTrue);
  });

  test('checkForPendingInvitations also surfaces 2+ active memberships for the select-business picker', () async {
    fakeClient.loginResult = const UserAuthResult(token: 'user-token-1', activeShopId: null, memberships: [
      {'shopId': 'shop-1', 'shopName': 'ABC Store', 'role': 'CASHIER', 'status': 'ACTIVE'},
      {'shopId': 'shop-2', 'shopName': 'XYZ Store', 'role': 'MANAGER', 'status': 'ACTIVE'},
    ]);

    final check = await repo.checkForPendingInvitations('9876543210', 'otp-token');

    expect(check.memberships, hasLength(2));
    expect(check.memberships.first.shopName, 'ABC Store');
    expect(check.invitations, isEmpty);
  });

  test('checkForPendingInvitations returns empty (never throws) on failure', () async {
    fakeClient.loginError = Exception('network down');

    final check = await repo.checkForPendingInvitations('9876543210', 'otp-token');

    expect(check.invitations, isEmpty);
    expect(check.memberships, isEmpty);
  });

  test('selectShopAndRefresh caches the fresh token and the new activeShopId', () async {
    fakeClient.loginResult =
        const UserAuthResult(token: 'user-token-1', activeShopId: null, memberships: []);
    await repo.ensureUserSession('9876543210', 'otp-token');
    fakeClient.selectShopTokenReturned = 'user-token-2';

    await repo.selectShopAndRefresh('shop-1');

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(AppConstants.keyUserBackendToken), 'user-token-2');
    expect(prefs.getString(AppConstants.keyActiveShopId), 'shop-1');
  });

  test('acceptInvitation requires a session and returns the enriched membership', () async {
    fakeClient.loginResult =
        const UserAuthResult(token: 'user-token-1', activeShopId: null, memberships: []);
    await repo.ensureUserSession('9876543210', 'otp-token');
    fakeClient.acceptResult = const AcceptedMembership(
      shopId: 'shop-1',
      shopName: 'ABC Store',
      ownerName: 'Ramesh',
      address: null,
      gstNumber: null,
      currency: 'INR',
      gstEnabled: true,
      defaultGstRate: 5.0,
      upiId: null,
    );

    final result = await repo.acceptInvitation('inv-1');
    expect(result.shopName, 'ABC Store');
  });

  group('QA-STAFF-01 session without a business heals itself', () {
    Future<void> signedInWithoutBusiness() async {
      fakeClient.loginResult =
          const UserAuthResult(token: 'stale-token', activeShopId: null, memberships: []);
      await repo.ensureUserSession('9876543210', 'otp-token');
      fakeClient.noBusinessUntilSelected = true;
    }

    test('a freshly registered owner (token minted before the shop existed) can open Manage Members', () async {
      await signedInWithoutBusiness();
      fakeClient.myMemberships = [
        {'shopId': 'shop-9', 'shopName': 'New Kirana', 'role': 'OWNER', 'status': 'ACTIVE'}
      ];
      fakeClient.members = const [
        Member(shopUserId: 'su-1', userId: 'user-1', name: 'Owner', phone: '9999900001', role: 'OWNER'),
      ];

      final members = await repo.listMembers(); // used to throw "No business selected"

      expect(members, hasLength(1));
      expect(fakeClient.selectedShopId, 'shop-9');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(AppConstants.keyUserBackendToken), 'refreshed-token');
      expect(prefs.getString(AppConstants.keyActiveShopId), 'shop-9');
    });

    test('the staff quota (Basic-plan staff text) is available after the same recovery, and only ONE recovery happens', () async {
      await signedInWithoutBusiness();
      fakeClient.myMemberships = [
        {'shopId': 'shop-9', 'shopName': 'S', 'role': 'OWNER', 'status': 'ACTIVE'}
      ];
      fakeClient.staffQuota = const UsageStat(used: 0, limit: 0, unlimited: false);
      await repo.listMembers();
      final quota = await repo.getStaffQuota();
      expect(quota.limit, 0);
      expect(fakeClient.selectShopCalls, 1, reason: 'the healed token is cached; no repeated select-shop');
    });

    test('several businesses and no remembered choice: never guess - ask the user to pick', () async {
      await signedInWithoutBusiness();
      fakeClient.myMemberships = [
        {'shopId': 'a', 'shopName': 'A', 'role': 'OWNER', 'status': 'ACTIVE'},
        {'shopId': 'b', 'shopName': 'B', 'role': 'CASHIER', 'status': 'ACTIVE'},
      ];
      await expectLater(repo.listMembers(), throwsA(isA<MemberApiException>()));
      expect(fakeClient.selectShopCalls, 0);
    });

    test('several businesses but one was chosen earlier: that one is re-selected', () async {
      await signedInWithoutBusiness();
      SharedPreferences.setMockInitialValues({AppConstants.keyUserBackendToken: 'stale-token', AppConstants.keyActiveShopId: 'b'});
      fakeClient.myMemberships = [
        {'shopId': 'a', 'shopName': 'A', 'role': 'OWNER', 'status': 'ACTIVE'},
        {'shopId': 'b', 'shopName': 'B', 'role': 'CASHIER', 'status': 'ACTIVE'},
      ];
      await repo.listMembers();
      expect(fakeClient.selectedShopId, 'b');
    });

    test('no memberships at all: a clear message instead of the raw server text', () async {
      await signedInWithoutBusiness();
      fakeClient.myMemberships = const [];
      await expectLater(
        repo.listMembers(),
        throwsA(isA<MemberApiException>().having((e) => e.message, 'message', isNot(contains('select-shop')))),
      );
    });

    test('other errors (e.g. permission denied) are NOT swallowed or retried', () async {
      fakeClient.loginResult = const UserAuthResult(token: 't', activeShopId: 's', memberships: []);
      await repo.ensureUserSession('9876543210', 'otp');
      expect(MemberRepository.isNoBusinessSelected(const MemberApiException('Forbidden', 403)), isFalse);
      expect(MemberRepository.isNoBusinessSelected(const MemberApiException('No business selected — call select-shop first', 404)), isTrue);
      expect(MemberRepository.isNoBusinessSelected(const MemberApiException('Not found', 404)), isFalse);
    });
  });
}
