// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import '../platform/platform.dart';
import '../theme.dart';
import '../app_context.dart';
import '../notification_sse.dart';
import '../url_router.dart';
import 'landing_page.dart';
import 'dashboard_page.dart';
import 'account_list_page.dart';
import 'account_detail_page.dart';
import 'product_catalog_page.dart';
import 'product_detail_page.dart';
import 'transfer_page.dart';
import 'payment_list_page.dart';
import 'lending_products_page.dart';
import 'credit_line_pages.dart';
import 'my_cards_page.dart';
import 'my_loans_page.dart';
import 'savings_products_page.dart';
import 'statements_page.dart';
import 'messages_page.dart';
import 'open_banking_consent_dashboard_page.dart';
import 'admin/admin_dashboard_page.dart';
import 'admin/admin_products_page.dart';
import 'admin/admin_open_banking_page.dart';
import 'onboarding_page.dart';
import 'lock_gate.dart';

/// Main app shell with navigation.
/// Shows landing page when signed out, dashboard when signed in.
///
/// Uses hash-based routing for web compatibility.
/// Sidebar navigation for: Dashboard, Accounts, Products, Transfers, Admin
class EBankShell extends StatefulWidget {
  const EBankShell({super.key});

  @override
  State<EBankShell> createState() => _EBankShellState();
}

class _EBankShellState extends State<EBankShell> {
  String _currentRoute = '/';
  NotificationSseClient? _sseClient;

  // Collapsible left rail (extended with labels vs. icons-only). The
  // preference persists through the platform seam so web (localStorage) and
  // native (support-dir file) each keep it across restarts.
  bool _railCollapsed = false;

  @override
  void initState() {
    super.initState();
    _currentRoute = currentRoute();
    loadSidebarCollapsed().then((collapsed) {
      if (mounted && collapsed != _railCollapsed) {
        setState(() => _railCollapsed = collapsed);
      }
    });
    // Browser back/forward. Native returns null - the platform back gesture is
    // handled by PopScope, and there is no URL hash to re-read.
    browserBackEvents?.listen((_) {
      if (mounted) {
        setState(() {
          _currentRoute = currentRoute();
        });
      }
    });
  }

  void _toggleRail() {
    setState(() => _railCollapsed = !_railCollapsed);
    saveSidebarCollapsed(_railCollapsed);
  }

  void _navigate(String route) {
    setState(() {
      _currentRoute = route;
    });
    navigateTo(route);
  }

  void _ensureSseClient(EBankContext appContext) {
    if (_sseClient == null && appContext.auth.isSignedIn) {
      final bffBase = appContext.runtimeContext.bffBaseUrl;
      if (bffBase.isNotEmpty) {
        _sseClient = NotificationSseClient(
          bffBaseUrl: bffBase,
          fetchUnreadCount: () async {
            final services = appContext.services;
            if (services == null) return 0;
            final resp = await services.post.get('/v1/messages', queryParams: {
              'mine': 'true',
              'unread': 'true',
              'limit': '500'
            });
            if (!resp.isSuccess) return 0;
            final data = resp.data?['data'] as List<dynamic>? ?? [];
            return data.length;
          },
        );
        _sseClient!.connect();
        _sseClient!.addListener(_onSseChanged);
      }
    }
  }

  void _onSseChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final appContext = EBankContextProvider.of(context);

    if (appContext == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    // Cache context and listen to auth state changes (add listener only once)
    if (_cachedContext != appContext) {
      _cachedContext?.auth.removeListener(_onAuthChanged);
      _cachedContext = appContext;
      appContext.auth.addListener(_onAuthChanged);
    }

    if (!appContext.auth.isLoaded) {
      // Auth state is still being resolved (BFF /auth/session call in
      // flight). Show a loading indicator instead of the LandingPage so
      // the user doesn't briefly see "Sign In" / "Sign Up" buttons that
      // flicker away once the session is verified.
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    if (!appContext.auth.isSignedIn) {
      return LandingPage(appContext: appContext);
    }

    final isAdmin = _isAdmin(appContext);

    _ensureSseClient(appContext);

    Widget content;
    switch (_currentRoute) {
      case '/':
        content = DashboardPage(appContext: appContext, onNavigate: _navigate);
        break;
      case '/accounts':
        content = AccountListPage(appContext: appContext);
        break;
      case '/products':
        content = ProductCatalogPage(appContext: appContext);
        break;
      case '/transfers':
        content = TransferPage(appContext: appContext);
        break;
      case '/onboarding':
        content = OnboardingPage(appContext: appContext);
        break;
      case '/payments':
        content = PaymentListPage(appContext: appContext);
        break;
      case '/lending':
        content = LendingProductsPage(appContext: appContext);
        break;
      case '/my-loans':
        content = MyLoansPage(appContext: appContext);
        break;
      case '/cards':
        content = MyCardsPage(appContext: appContext);
        break;
      case '/credit-line':
        content = MyCreditLinePage(appContext: appContext);
        break;
      case '/card':
        content = CardActivityPage(appContext: appContext);
        break;
      case '/savings':
        content = SavingsProductsPage(appContext: appContext);
        break;
      case '/statements':
        content = StatementsPage(appContext: appContext);
        break;
      case '/open-banking/consents':
        content = OpenBankingConsentDashboardPage(appContext: appContext);
        break;
      case '/messages':
        content = MessagesPage(appContext: appContext, sseClient: _sseClient);
        break;
      case '/admin':
        content = isAdmin
            ? AdminDashboardPage(appContext: appContext)
            : const _AccessDeniedPage();
        break;
      case '/admin/products':
        content = isAdmin
            ? AdminProductsPage(appContext: appContext)
            : const _AccessDeniedPage();
        break;
      case '/admin/open-banking':
        content = isAdmin
            ? AdminOpenBankingPage(appContext: appContext)
            : const _AccessDeniedPage();
        break;
      default:
        content = DashboardPage(appContext: appContext);
    }

    // A phone cannot afford a permanent 240px sidebar: on a 411px-wide
    // viewport it left the page 171px and each page overflowed horizontally.
    // Below the breakpoint the navigation moves into a Drawer, which is the
    // conventional phone pattern and keeps the full width for content.
    final compact = MediaQuery.sizeOf(context).width < 700;

    final shell = Scaffold(
      appBar: compact
          ? AppBar(
              title: Text(appContext.runtimeContext.appName.isNotEmpty
                  ? appContext.runtimeContext.appName
                  : 'Bank8:eBank',
                  style: Sentin8Text.headlineMedium),
              backgroundColor: Sentin8Colors.surface,
              foregroundColor: Sentin8Colors.textPrimary,
              elevation: 0,
            )
          : null,
      drawer: compact
          ? Drawer(
              child: _buildSidebar(appContext, isAdmin, collapsible: false))
          : null,
      body: compact
          ? content
          : Row(
              children: [
                _buildSidebar(appContext, isAdmin, collapsible: true),
                VerticalDivider(width: 1, color: Sentin8Colors.border),
                // Each page returns its own Scaffold and owns its own
                // scrolling, so it must receive a BOUNDED height. Wrapping it
                // in a SingleChildScrollView handed it an unbounded height
                // constraint and a Scaffold under those constraints requests
                // infinite height: "RenderConstrainedBox object was given an
                // infinite size during layout", which replaced the signed-in
                // dashboard with an error box.
                Expanded(
                  child: content,
                ),
              ],
            ),
    );
    // APP-8: the signed-in shell sits behind the app lock. The lock prompts
    // with the platform biometric (device credential as the fallback) and
    // re-locks after the background timeout; "Sign in again" clears the
    // session rather than leaving a credential at rest.
    return LockGate(
      onSignOut: () => appContext.auth.signOut(),
      child: shell,
    );
  }

  Widget _buildSidebar(
    EBankContext appContext,
    bool isAdmin, {
    bool collapsible = false,
  }) {
    // The brand header shows the APP's own name beside the tenant's logo -
    // the tenant is represented by the logo alone, never by its name.
    final appName = appContext.runtimeContext.appName.isNotEmpty
        ? appContext.runtimeContext.appName
        : 'Bank8:eBank';
    final logoUrl = appContext.runtimeContext.brandLogoUrl;
    final collapsed = collapsible && _railCollapsed;
    // Material, not Container: the navigation items are ListTiles, and a
    // ListTile paints its background and ink splash on its nearest Material
    // ancestor. A `Container(color:)` in between renders a ColoredBox that
    // hides both, which trips a framework assertion ("ListTile background
    // color or ink splashes may be invisible") that REPLACES the whole
    // dashboard with an error box - the signed-in home never rendered.
    return Material(
      color: Sentin8Colors.surface,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: collapsed ? 72 : 240,
        child: Column(
          children: [
            SidebarBrand(
              logoUrl: logoUrl,
              appName: appName,
              fallbackIcon: Icons.account_balance,
              collapsed: collapsed,
              onToggle: collapsible ? _toggleRail : null,
            ),
            const Divider(),
            // Notification bell with unread badge. In the collapsed rail the
            // label is dropped and the badge remains on the icon.
            if (_sseClient != null)
              _NotificationBell(
                unreadCount: _sseClient!.unreadCount,
                onTap: () => _navigate('/messages'),
                collapsed: collapsed,
              ),
            // Nav list scrolls if it overflows the viewport; the user
            // menu below stays pinned to the bottom.
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    _NavItem(
                      icon: Icons.dashboard_outlined,
                      label: 'Dashboard',
                      route: '/',
                      current: _currentRoute,
                      onTap: _navigate,
                      collapsed: collapsed,
                    ),
                    _NavItem(
                      icon: Icons.account_balance_wallet_outlined,
                      label: 'Accounts',
                      route: '/accounts',
                      current: _currentRoute,
                      onTap: _navigate,
                      collapsed: collapsed,
                    ),
                    _NavItem(
                      icon: Icons.person_add_alt_outlined,
                      label: 'Open an account',
                      route: '/onboarding',
                      current: _currentRoute,
                      onTap: _navigate,
                      collapsed: collapsed,
                    ),
                    _NavItem(
                      icon: Icons.category_outlined,
                      label: 'Products',
                      route: '/products',
                      current: _currentRoute,
                      onTap: _navigate,
                      collapsed: collapsed,
                    ),
                    _NavItem(
                      icon: Icons.swap_horiz,
                      label: 'Transfers',
                      route: '/transfers',
                      current: _currentRoute,
                      onTap: _navigate,
                      collapsed: collapsed,
                    ),
                    _NavItem(
                      icon: Icons.payments_outlined,
                      label: 'Payments',
                      route: '/payments',
                      current: _currentRoute,
                      onTap: _navigate,
                      collapsed: collapsed,
                    ),
                    _NavItem(
                      icon: Icons.request_quote_outlined,
                      label: 'Lending',
                      route: '/lending',
                      current: _currentRoute,
                      onTap: _navigate,
                      collapsed: collapsed,
                    ),
                    _NavItem(
                      icon: Icons.receipt_long_outlined,
                      label: 'My Loans',
                      route: '/my-loans',
                      current: _currentRoute,
                      onTap: _navigate,
                      collapsed: collapsed,
                    ),
                    _NavItem(
                      icon: Icons.credit_card_outlined,
                      label: 'My Cards',
                      route: '/cards',
                      current: _currentRoute,
                      onTap: _navigate,
                      collapsed: collapsed,
                    ),
                    // The card product section: visible only when a
                    // composed credit provider is present for this
                    // session - DISCOVERED from the granted scopes, so a
                    // deployment without one hides the section entirely
                    // (fail-closed by construction; no provider name is
                    // compiled into this app).
                    if (appContext.services?.credit != null) ...[
                      _NavItem(
                        icon: Icons.credit_card_outlined,
                        label: 'My Credit Line',
                        route: '/credit-line',
                        current: _currentRoute,
                        onTap: _navigate,
                        collapsed: collapsed,
                      ),
                      _NavItem(
                        icon: Icons.credit_score_outlined,
                        label: 'Card Activity',
                        route: '/card',
                        current: _currentRoute,
                        onTap: _navigate,
                        collapsed: collapsed,
                      ),
                    ],
                    _NavItem(
                      icon: Icons.savings_outlined,
                      label: 'Savings',
                      route: '/savings',
                      current: _currentRoute,
                      onTap: _navigate,
                      collapsed: collapsed,
                    ),
                    _NavItem(
                      icon: Icons.description_outlined,
                      label: 'Statements',
                      route: '/statements',
                      current: _currentRoute,
                      onTap: _navigate,
                      collapsed: collapsed,
                    ),
                    _NavItem(
                      icon: Icons.shield_outlined,
                      label: 'Data Sharing',
                      route: '/open-banking/consents',
                      current: _currentRoute,
                      onTap: _navigate,
                      collapsed: collapsed,
                    ),
                    _NavItem(
                      icon: Icons.mail_outline,
                      label: 'Messages',
                      route: '/messages',
                      current: _currentRoute,
                      onTap: _navigate,
                      collapsed: collapsed,
                    ),
                    if (isAdmin) ...[
                      const Divider(),
                      _NavItem(
                        icon: Icons.admin_panel_settings_outlined,
                        label: 'Admin',
                        route: '/admin',
                        current: _currentRoute,
                        onTap: _navigate,
                        collapsed: collapsed,
                      ),
                      _NavItem(
                        icon: Icons.category_outlined,
                        label: 'Admin: Products',
                        route: '/admin/products',
                        current: _currentRoute,
                        onTap: _navigate,
                        collapsed: collapsed,
                      ),
                      _NavItem(
                        icon: Icons.shield_outlined,
                        label: 'Admin: Open Banking',
                        route: '/admin/open-banking',
                        current: _currentRoute,
                        onTap: _navigate,
                        collapsed: collapsed,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const Divider(),
            UserMenu(auth: appContext.auth, collapsed: collapsed),
          ],
        ),
      ),
    );
  }

  bool _isAdmin(EBankContext appContext) {
    // eBank admin surfaces are guarded by the app-declared `ebank:admin`
    // role-marker scope. That scope is granted exclusively to members of
    // the `ebank-admin` role, which App provisions in `auth_roles`
    // when the listing is installed in a target org/env.
    //
    // We use an exact match against `ebank:admin` - a substring match
    // would false-positive on ebank customer accounts that hold
    // `fdx:admin` / `fdx:provider:write:admin` etc.
    //
    // Per SDK8 §3.9, server enforcement is mandatory - this client
    // guard only hides UI affordances.
    return appContext.auth.state.scopes.contains('ebank:admin');
  }

  EBankContext? _cachedContext;

  void _onAuthChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _cachedContext?.auth.removeListener(_onAuthChanged);
    _sseClient?.removeListener(_onSseChanged);
    _sseClient?.dispose();
    super.dispose();
  }
}

class _NotificationBell extends StatelessWidget {
  final int unreadCount;
  final VoidCallback onTap;
  final bool collapsed;

  const _NotificationBell({
    required this.unreadCount,
    required this.onTap,
    this.collapsed = false,
  });

  @override
  Widget build(BuildContext context) {
    final badge = unreadCount > 0
        ? Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: Sentin8Colors.error,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              unreadCount > 99 ? '99+' : unreadCount.toString(),
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w600),
            ),
          )
        : null;
    if (collapsed) {
      return Semantics(
        button: true,
        label: 'Messages',
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: Sentin8Spacing.sm),
            child: Center(
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(Icons.notifications_outlined,
                      color: Theme.of(context).colorScheme.primary, size: 22),
                  if (badge != null)
                    Positioned(top: -6, right: -10, child: badge),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return Semantics(
      button: true,
      label: 'Messages',
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(
              horizontal: Sentin8Spacing.lg, vertical: Sentin8Spacing.sm),
          child: Row(
            children: [
              Icon(Icons.notifications_outlined,
                  color: Theme.of(context).colorScheme.primary, size: 20),
              const SizedBox(width: Sentin8Spacing.sm),
              Text('Messages',
                  style: Sentin8Text.bodyMedium
                      .copyWith(color: Theme.of(context).colorScheme.primary)),
              const Spacer(),
              if (badge != null) badge,
            ],
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final String route;
  final String current;
  final ValueChanged<String> onTap;
  final bool collapsed;

  const _NavItem({
    required this.icon,
    required this.label,
    required this.route,
    required this.current,
    required this.onTap,
    this.collapsed = false,
  });

  @override
  Widget build(BuildContext context) {
    final isActive = current == route;
    final primary = Theme.of(context).colorScheme.primary;
    if (collapsed) {
      return Semantics(
        button: true,
        selected: isActive,
        label: label,
        child: InkWell(
          onTap: () => onTap(route),
          child: Container(
            height: 44,
            alignment: Alignment.center,
            decoration: isActive
                ? BoxDecoration(
                    color: primary.withValues(alpha: 0.08),
                    border: Border(
                      left: BorderSide(color: primary, width: 3),
                    ),
                  )
                : null,
            child: Tooltip(
              message: label,
              excludeFromSemantics: true,
              child: Icon(
                icon,
                size: 22,
                color: isActive ? primary : Sentin8Colors.textSecondary,
              ),
            ),
          ),
        ),
      );
    }
    return Semantics(
      button: true,
      selected: isActive,
      label: label,
      child: ListTile(
        leading: Icon(icon,
            color: isActive ? primary : Sentin8Colors.textSecondary),
        title: Text(
          label,
          style: TextStyle(
            color: isActive ? primary : Sentin8Colors.textPrimary,
            fontWeight: isActive ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
        selected: isActive,
        selectedTileColor: primary.withValues(alpha: 0.08),
        onTap: () => onTap(route),
      ),
    );
  }
}

class _AccessDeniedPage extends StatelessWidget {
  const _AccessDeniedPage();
  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.lock_outline, size: 48, color: Sentin8Colors.error),
            SizedBox(height: Sentin8Spacing.md),
            Text('Access Denied', style: Sentin8Text.headlineMedium),
            SizedBox(height: Sentin8Spacing.sm),
            Text('You do not have permission to access this page.',
                style: Sentin8Text.bodyMedium),
          ],
        ),
      ),
    );
  }
}
