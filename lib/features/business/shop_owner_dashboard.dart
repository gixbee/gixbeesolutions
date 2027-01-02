import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../repositories/business_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/models/shop_subscription.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/module_route.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../home/offer_categories.dart';
import '../home/shop_discovery.dart';
import '../home/shop_offers_detail.dart';
import '../profile/support_tickets_screen.dart';
import 'business_operators_screen.dart';
import 'business_thumbnail.dart';
import 'deleted_businesses_screen.dart';
import 'shop_gallery_screen.dart';
import 'shop_offers_screen.dart';
import 'shop_profile_screen.dart';
import 'shop_subscription_screen.dart';

class ShopOwnerDashboard extends ConsumerStatefulWidget {
  const ShopOwnerDashboard(
      {super.key, required this.business, this.operatorRole});
  final Business business;
  final String? operatorRole;

  @override
  ConsumerState<ShopOwnerDashboard> createState() => _ShopOwnerDashboardState();
}

class _ShopOwnerDashboardState extends ConsumerState<ShopOwnerDashboard> {
  late final _subscription = shopSubscriptionProvider(widget.business.id);
  late final Timer _timer;
  late final AppLifecycleListener _lifecycle;
  bool get _owner => widget.operatorRole == null;
  bool get _manage => _owner || widget.operatorRole == 'MANAGER';

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => _refresh());
    _lifecycle = AppLifecycleListener(onResume: _refresh);
  }

  void _refresh() {
    if (mounted &&
        ModalRoute.of(context)?.isCurrent == true &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
        !ref.read(_subscription).isLoading) {
      ref.invalidate(_subscription);
    }
  }

  @override
  void dispose() {
    _timer.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _open(Widget page, {bool mayDelete = false}) async {
    final deleted = await Navigator.push<Object?>(
        context, ModuleRoute<Object?>.business(builder: (_) => page));
    if (!mounted) return;
    ref.invalidate(shopDiscoveryProvider);
    if (mayDelete && deleted == true) {
      ref.invalidate(myBusinessesProvider);
      Navigator.pop(context);
      return;
    }
    ref.invalidate(_subscription);
  }

  void _hub(Business shop, int tab,
          {bool history = false, bool create = false}) =>
      _open(ShopOffersScreen(
        business: shop,
        initialTab: tab,
        initialHistory: history,
        startCreating: create,
        isOperator: !_owner,
        canManageOffers: _manage,
      ));

  @override
  Widget build(BuildContext context) => BusinessWorkspace(builder: (context) {
        final plan = ref.watch(_subscription);
        final current = _owner
            ? ref.watch(myBusinessesProvider.select((rows) => rows.value
                ?.where((shop) => shop.id == widget.business.id)
                .firstOrNull))
            : null;
        return Scaffold(
          appBar: AppBar(centerTitle: true, title: const Text('My business')),
          body: SafeArea(
            child: plan.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => GxNetworkError(
                  error: error,
                  title: 'Could not load shop access',
                  onRetry: () => ref.invalidate(_subscription)),
              data: (data) => _body(context, data, current ?? widget.business),
            ),
          ),
        );
      });

  Widget _body(BuildContext context, ShopSubscription sub, Business business) {
    final colors = Theme.of(context).colorScheme;
    final theme = Theme.of(context).textTheme;
    final verified = business.status == 'VERIFIED';
    final category = business.shopCategory ?? business.specialty ?? 'Shop';
    final today = DateTime.now().toUtc().add(const Duration(minutes: 330));
    final manage = [
      if (_manage)
        _ShopLink(
            Icons.sell_outlined,
            'My offers',
            '${sub.walkIns} active walk-in · ${sub.dailyBatches} daily coupon ${sub.dailyBatches == 1 ? "batch" : "batches"}',
            () => _hub(business, 0)),
      _ShopLink(
          Icons.history,
          'Coupon history',
          'View completed and past coupons',
          () => _hub(business, 2, history: true)),
      _ShopLink(
          Icons.settings_outlined,
          'Business settings',
          _owner
              ? 'Profile, team, photos and plans'
              : 'Profile, photos and help',
          () =>
              _open(_ShopSettings(business, owner: _owner), mayDelete: _owner)),
    ];
    return Center(
        child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: RefreshIndicator(
              onRefresh: () => ref.refresh(_subscription.future),
              child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                  children: [
                    _identity(
                        context, business, category, sub.photos.firstOrNull),
                    const SizedBox(height: 16),
                    if (verified) ...[
                      OutlinedButton(
                          onPressed: () =>
                              _open(ShopOffersDetail.preview(business)),
                          style: OutlinedButton.styleFrom(
                              backgroundColor: colors.surface,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 10)),
                          child: const Row(children: [
                            Icon(Icons.visibility_outlined, size: 20),
                            SizedBox(width: 10),
                            Expanded(
                                child: Text('Preview My Listing',
                                    style: TextStyle(
                                        fontWeight: FontWeight.w700))),
                            Icon(Icons.chevron_right, size: 20)
                          ])),
                    ] else
                      const Text(
                          'Offers will appear to customers once your business is verified.'),
                    const SizedBox(height: 16),
                    Card(
                        margin: EdgeInsets.zero,
                        child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Wrap(
                                      alignment: WrapAlignment.spaceBetween,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      spacing: 6,
                                      children: [
                                        Text('Today',
                                            style: theme.titleMedium?.copyWith(
                                                fontWeight: FontWeight.w700)),
                                        Text(
                                            '${DateFormat('d MMM yyyy').format(today)} IST',
                                            style: theme.bodySmall),
                                      ]),
                                  const SizedBox(height: 12),
                                  IntrinsicHeight(
                                      child: Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                        _metric(
                                            context,
                                            'Coupons left',
                                            sub.couponsLeft,
                                            () => _hub(business, 1)),
                                        const VerticalDivider(width: 1),
                                        _metric(
                                            context,
                                            'To redeem',
                                            sub.pendingClaims,
                                            () => _hub(business, 2)),
                                        const VerticalDivider(width: 1),
                                        _metric(
                                            context,
                                            'Redeemed',
                                            sub.redeemedToday,
                                            () => _hub(business, 2,
                                                history: true)),
                                      ])),
                                ]))),
                    const SizedBox(height: 16),
                    if (_manage) ...[
                      _ShopLink(
                          Icons.add,
                          'Create offer',
                          'Walk-in offer or daily coupon',
                          () => _hub(business, 0, create: true),
                          primary: true),
                      const SizedBox(height: 10),
                    ],
                    _ShopLink(
                        Icons.confirmation_number_outlined,
                        'Redeem coupon',
                        'Enter the customer’s GX code',
                        () => _hub(business, 2),
                        action: true),
                    const SizedBox(height: 22),
                    Text('Manage',
                        style: theme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    _LinkGroup(manage),
                  ]),
            )));
  }

  Widget _identity(
      BuildContext context, Business shop, String category, String? cover) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final label = switch (shop.status) {
      'VERIFIED' => 'Verified',
      'REJECTED' => 'Rejected',
      'NEEDS_CHANGES' => 'Needs changes',
      _ => 'Pending verification',
    };
    return Row(children: [
      BusinessThumbnail(coverImageUrl: cover, shopCategory: category, size: 54),
      const SizedBox(width: 12),
      Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(shop.name,
            style: text.titleLarge
                ?.copyWith(fontSize: 19, fontWeight: FontWeight.bold)),
        const SizedBox(height: 3),
        Text(shopCategoryLabel(category), style: text.bodyMedium),
        const SizedBox(height: 5),
        Wrap(
            spacing: 6,
            runSpacing: 5,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(
                      color: colors.primaryContainer,
                      borderRadius: BorderRadius.circular(12)),
                  child: Text(label,
                      style: text.labelMedium?.copyWith(
                          color: colors.primary, fontWeight: FontWeight.bold))),
              if (!_owner)
                Text(_manage ? 'Manager' : 'Cashier', style: text.labelMedium),
            ]),
      ])),
    ]);
  }

  Widget _metric(
          BuildContext context, String label, int value, VoidCallback open) =>
      Expanded(
          child: InkWell(
              onTap: open,
              child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 3, vertical: 6),
                  child: Column(children: [
                    Text('$value',
                        style: TextStyle(
                            fontSize: 25,
                            height: 1.2,
                            fontWeight: FontWeight.w700,
                            color: businessAccent(context))),
                    const SizedBox(height: 5),
                    Text(label,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall),
                  ]))));
}

class _ShopSettings extends StatelessWidget {
  const _ShopSettings(this.shop, {required this.owner});
  final Business shop;
  final bool owner;

  @override
  Widget build(BuildContext context) => BusinessWorkspace(builder: (context) {
        Future<void> open(Widget page, {bool mayDelete = false}) async {
          final result = await Navigator.of(context).push<Object?>(
              ModuleRoute<Object?>.business(builder: (_) => page));
          if (mayDelete && result == true && context.mounted) {
            Navigator.pop(context, true);
          }
        }

        return Scaffold(
            appBar: AppBar(title: const Text('Business settings')),
            body: SafeArea(
                child: Center(
                    child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 680),
                        child: ListView(
                            padding: const EdgeInsets.all(16),
                            children: [
                              if (!owner)
                                const Padding(
                                    padding: EdgeInsets.only(bottom: 14),
                                    child: Text(
                                        'Business settings are managed by the owner.')),
                              _LinkGroup([
                                _ShopLink(
                                    Icons.storefront_outlined,
                                    'Business profile',
                                    owner
                                        ? 'Contact, opening hours and billing'
                                        : 'Contact and opening hours',
                                    () => open(
                                        ShopProfileScreen(
                                            business: shop, isOperator: !owner),
                                        mayDelete: owner)),
                                _ShopLink(
                                    Icons.collections_outlined,
                                    'Photos & gallery',
                                    owner
                                        ? 'Manage your customer listing'
                                        : 'View the public gallery',
                                    () => open(ShopGalleryScreen(
                                        business: shop, isOperator: !owner))),
                                if (owner) ...[
                                  _ShopLink(
                                      Icons.group_outlined,
                                      'Operators',
                                      'Manage team access',
                                      () => open(BusinessOperatorsScreen(
                                          business: shop))),
                                  _ShopLink(
                                      Icons.workspace_premium_outlined,
                                      'Shop plans',
                                      'View, upgrade or renew your plan',
                                      () => open(ShopSubscriptionScreen(
                                          business: shop))),
                                  _ShopLink(
                                      Icons.forum_outlined,
                                      'Enquiries',
                                      'View customer messages and packages',
                                      () => open(ShopOffersScreen(
                                          business: shop, initialTab: 3))),
                                ],
                                _ShopLink(
                                    Icons.help_outline,
                                    'Help & support',
                                    'Get assistance',
                                    () => open(const SupportTicketsScreen())),
                              ]),
                              if (owner && shop.status == 'VERIFIED') ...[
                                const SizedBox(height: 18),
                                DeleteShopButton(business: shop),
                              ],
                            ])))));
      });
}

class _LinkGroup extends StatelessWidget {
  const _LinkGroup(this.links);
  final List<_ShopLink> links;
  @override
  Widget build(BuildContext context) => Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      child: Column(children: [
        for (final (i, link) in links.indexed) ...[
          if (i > 0) const Divider(height: 1, indent: 14, endIndent: 14),
          link,
        ]
      ]));
}

class _ShopLink extends StatelessWidget {
  const _ShopLink(this.icon, this.title, this.subtitle, this.onTap,
      {this.primary = false, this.action = false});
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool primary;
  final bool action;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accent = primary ? Colors.white : colors.primary;
    final row = InkWell(
        onTap: onTap,
        child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                      color: primary
                          ? Colors.white.withValues(alpha: .15)
                          : colors.primaryContainer,
                      borderRadius: BorderRadius.circular(12)),
                  child: Icon(icon, color: accent)),
              const SizedBox(width: 12),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(title,
                        style: TextStyle(
                            color:
                                primary || action ? accent : colors.onSurface,
                            fontSize: 15,
                            fontWeight: FontWeight.w700)),
                    const SizedBox(height: 3),
                    Text(subtitle,
                        style: TextStyle(
                            fontSize: 12,
                            height: 1.4,
                            color: primary
                                ? Colors.white
                                : colors.onSurfaceVariant)),
                  ])),
              const SizedBox(width: 6),
              Icon(
                  primary || action ? Icons.arrow_forward : Icons.chevron_right,
                  color: accent,
                  size: 20)
            ])));
    if (!primary && !action) return row;
    return Material(
        color: primary ? businessActionGreen : colors.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
            side: BorderSide(
                color: primary ? businessActionGreen : colors.outlineVariant),
            borderRadius: BorderRadius.circular(16)),
        child: row);
  }
}
