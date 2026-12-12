import 'package:flutter/material.dart';
import '../../features/billing/providers/billing_providers.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../features/auth/screens/splash_screen.dart';
import '../../features/auth/screens/onboarding_screen.dart';
import '../../features/auth/screens/login_screen.dart';
import '../../features/auth/screens/shop_setup_screen.dart';
import '../../features/auth/screens/profile_screen.dart';
import '../../features/auth/screens/edit_profile_screen.dart';
import '../../features/auth/screens/change_phone_screen.dart';
import '../../features/home/screens/home_screen.dart';
import '../../features/billing/screens/billing_screen.dart';
import '../../features/billing/screens/bills_screen.dart';
import '../../features/billing/screens/bill_detail_screen.dart';
import '../../features/billing/screens/voice_billing_screen.dart';
import '../../features/billing/screens/invoice_preview_screen.dart';
import '../../features/inventory/screens/inventory_screen.dart';
import '../../features/inventory/screens/add_item_screen.dart';
import '../../features/inventory/screens/item_details_screen.dart';
import '../../features/inventory/screens/barcode_preview_screen.dart';
import '../../features/customers/screens/customer_list_screen.dart';
import '../../features/customers/screens/customer_details_screen.dart';
import '../../features/customers/screens/edit_customer_screen.dart';
import '../../shared/models/customer.dart';
import '../../features/reports/screens/reports_screen.dart';
import '../../features/ai_manager/screens/ai_manager_screen.dart';
import '../../features/notifications/screens/notifications_screen.dart';
import '../../features/settings/screens/backup_restore_screen.dart';
import '../../features/printer/screens/printer_settings_screen.dart';
import '../../features/subscription/screens/subscription_screen.dart';
import '../../features/sync/screens/sync_issues_screen.dart';
import '../../features/members/screens/manage_members_screen.dart';
import '../../features/members/screens/join_business_screen.dart';
import '../../features/members/screens/select_business_screen.dart';
import '../../features/members/models/membership.dart';
import '../../features/subscription/repositories/subscription_repository.dart';
import '../../shared/widgets/main_shell.dart';
import '../di/injector.dart';
import '../utils/constants.dart';

final _rootKey = GlobalKey<NavigatorState>();
final _shellKey = GlobalKey<NavigatorState>();

// Every catalog module that has a real screen behind it (see prisma/seed.js's
// MODULES on the backend — the two exceptions are 'billing' and 'inventory',
// which each have a second top-level entry route below). Keyed by the route
// prefix that module owns; a sub-route inherits its parent's gate (e.g.
// '/inventory/item/42' is gated by 'inventory' via the '/inventory' entry).
// Every module here is in every plan today (only reports/ai_manager
// currently differ — see PLAN_MODULES), so this doesn't restrict anyone
// right now; it's what makes a future plan change or a per-shop
// ShopModuleOverride revocation actually take effect everywhere, not just
// wherever someone remembered to add a check.
const _gatedRoutePrefixes = <String, String>{
  '/billing': 'billing',
  '/bills': 'billing',
  '/inventory': 'inventory',
  '/customers': 'customers',
  '/reports': 'reports',
  '/ai-manager': 'ai_manager',
  '/profile/printer': 'printer',
  '/notifications': 'notifications',
};

/// Pure and separately testable from the async redirect below — which
/// module (if any) gates [location]. A location matches a prefix exactly or
/// as one of its sub-routes ('/inventory/add' matches '/inventory', but
/// '/inventory-report' — if that ever existed — deliberately would not).
@visibleForTesting
String? moduleForGatedLocation(String location) {
  for (final entry in _gatedRoutePrefixes.entries) {
    if (location == entry.key || location.startsWith('${entry.key}/')) {
      return entry.value;
    }
  }
  return null;
}

GoRouter createRouter() => GoRouter(
      navigatorKey: _rootKey,
      initialLocation: '/splash',
      // The home screen's Quick Actions tiles already grey themselves out
      // and show an upgrade message for a disabled module — but that's a
      // per-button courtesy, easily missed at any OTHER way into the same
      // route (the drawer's nav tiles, a deep link, browser back/forward on
      // web). This is the actual backstop: it runs for every navigation to
      // a gated route regardless of how it was reached.
      redirect: (context, state) async {
        final moduleKey = moduleForGatedLocation(state.matchedLocation);
        if (moduleKey == null) return null;
        final status = await getIt<SubscriptionRepository>().getCachedStatus();
        // No cached status yet (brand-new install, never checked in) —
        // fail open, the same rule SubscriptionNotifier.isModuleEnabled
        // uses for the exact same reason.
        if (status == null) return null;
        return status.isModuleEnabled(moduleKey) ? null : '/home';
      },
      routes: [
        GoRoute(
          path: '/splash',
          builder: (_, __) => const SplashScreen(),
        ),
        GoRoute(
          path: '/onboarding',
          builder: (_, __) => const OnboardingScreen(),
        ),
        GoRoute(
          path: '/login',
          builder: (_, __) => const LoginScreen(),
        ),
        GoRoute(
          path: '/setup',
          builder: (_, __) => const ShopSetupScreen(),
        ),
        GoRoute(
          path: '/join-business',
          builder: (context, state) {
            final extra = state.extra as Map<String, String>;
            return JoinBusinessScreen(phone: extra['phone']!, otpToken: extra['otpToken']!);
          },
        ),
        GoRoute(
          path: '/select-business',
          builder: (context, state) {
            final extra = state.extra as Map<String, dynamic>;
            return SelectBusinessScreen(
              phone: extra['phone'] as String,
              memberships: extra['memberships'] as List<Membership>,
            );
          },
        ),

        ShellRoute(
          navigatorKey: _shellKey,
          builder: (_, __, child) => MainShell(child: child),
          routes: [
            GoRoute(
              path: '/home',
              builder: (_, __) => const HomeScreen(),
            ),
            GoRoute(
              path: '/profile',
              builder: (_, __) => const ProfileScreen(),
              routes: [
                GoRoute(
                  path: 'edit',
                  parentNavigatorKey: _rootKey,
                  builder: (_, __) => const EditProfileScreen(),
                ),
                GoRoute(
                  path: 'change-phone',
                  parentNavigatorKey: _rootKey,
                  builder: (_, __) => const ChangePhoneScreen(),
                ),
                GoRoute(
                  path: 'printer',
                  parentNavigatorKey: _rootKey,
                  builder: (_, __) => const PrinterSettingsScreen(),
                ),
                GoRoute(
                  path: 'backup',
                  parentNavigatorKey: _rootKey,
                  builder: (_, __) => const BackupRestoreScreen(),
                ),
                GoRoute(
                  path: 'subscription',
                  parentNavigatorKey: _rootKey,
                  builder: (_, __) => const SubscriptionScreen(),
                ),
                GoRoute(
                  path: 'sync-issues',
                  parentNavigatorKey: _rootKey,
                  builder: (_, __) => const SyncIssuesScreen(),
                ),
                GoRoute(
                  path: 'members',
                  parentNavigatorKey: _rootKey,
                  builder: (_, __) => const ManageMembersScreen(),
                ),
              ],
            ),
            GoRoute(
              path: '/billing',
              builder: (context, state) => BillingScreen(
                initialCustomer: state.extra is Customer ? state.extra as Customer : null,
                initialVoice: state.extra is VoiceBillingEntry ? state.extra as VoiceBillingEntry : null,
              ),
              routes: [
                GoRoute(
                  path: 'voice',
                  parentNavigatorKey: _rootKey,
                  builder: (_, __) => const VoiceBillingScreen(),
                ),
                GoRoute(
                  path: 'invoice',
                  parentNavigatorKey: _rootKey,
                  builder: (context, state) {
                    final extra = state.extra as Map<String, dynamic>?;
                    return InvoicePreviewScreen(invoiceData: extra);
                  },
                ),
              ],
            ),
            GoRoute(
              path: '/inventory',
              builder: (_, __) => const InventoryScreen(),
              routes: [
                GoRoute(
                  path: 'add',
                  parentNavigatorKey: _rootKey,
                  builder: (context, state) {
                    final itemId = state.extra as int?;
                    return AddItemScreen(itemId: itemId);
                  },
                ),
                GoRoute(
                  path: 'item/:id',
                  parentNavigatorKey: _rootKey,
                  builder: (context, state) {
                    final id = int.parse(state.pathParameters['id']!);
                    return ItemDetailsScreen(itemId: id);
                  },
                ),
                GoRoute(
                  path: 'barcode-preview',
                  parentNavigatorKey: _rootKey,
                  builder: (context, state) {
                    final args = state.extra as Map<String, String>;
                    return BarcodePreviewScreen(
                      barcode: args['barcode']!,
                      itemName: args['itemName']!,
                    );
                  },
                ),
              ],
            ),
            GoRoute(
              path: '/customers',
              builder: (_, __) => const CustomerListScreen(),
              routes: [
                GoRoute(
                  path: ':id',
                  parentNavigatorKey: _rootKey,
                  builder: (context, state) {
                    final id = int.parse(state.pathParameters['id']!);
                    return CustomerDetailsScreen(customerId: id);
                  },
                  routes: [
                    GoRoute(
                      path: 'edit',
                      parentNavigatorKey: _rootKey,
                      builder: (context, state) {
                        final customer = state.extra as Customer;
                        return EditCustomerScreen(customer: customer);
                      },
                    ),
                  ],
                ),
              ],
            ),
            GoRoute(
              path: '/bills',
              builder: (_, __) => const BillsScreen(),
            ),
            GoRoute(
              path: '/reports',
              builder: (_, __) => const ReportsScreen(),
            ),
            GoRoute(
              path: '/ai-manager',
              builder: (_, __) => const AIManagerScreen(),
            ),
          ],
        ),

        GoRoute(
          path: '/bills/:id',
          parentNavigatorKey: _rootKey,
          builder: (context, state) {
            final id = int.parse(state.pathParameters['id']!);
            return BillDetailScreen(invoiceId: id);
          },
        ),

        GoRoute(
          path: '/notifications',
          parentNavigatorKey: _rootKey,
          builder: (_, __) => const NotificationsScreen(),
        ),
      ],
    );

Future<String> getInitialRoute() async {
  final prefs = await SharedPreferences.getInstance();
  final isLoggedIn = prefs.getBool(AppConstants.keyIsLoggedIn) ?? false;
  final isSetupComplete = prefs.getBool(AppConstants.keyIsSetupComplete) ?? false;
  if (!isLoggedIn) return '/onboarding';
  if (!isSetupComplete) return '/setup';
  return '/home';
}
