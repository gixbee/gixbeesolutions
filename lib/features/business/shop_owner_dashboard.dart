import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/business_repository.dart';
import '../../shared/media/profile_photo.dart' show resolveProfileImageUrl;
import '../../shared/models/business.dart';
import '../../shared/models/shop_subscription.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/module_route.dart';
import '../../shared/widgets/gx_network_error.dart';
import 'business_operators_screen.dart';
import 'deleted_businesses_screen.dart';
import 'shop_category_icon.dart';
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
    if (mayDelete && deleted == true) {
      ref.invalidate(myBusinessesProvider);
      Navigator.pop(context);
      return;
    }
    ref.invalidate(_subscription);
  }

  void _hub(int tab) => _open(ShopOffersScreen(
      business: widget.business,
      initialTab: tab,
      isOperator: !_owner,
      canManageOffers: _manage));

  @override
  Widget build(BuildContext context) => BusinessWorkspace(builder: (context) {
        final plan = ref.watch(_subscription);
        return Scaffold(
          appBar: AppBar(title: const Text('Dashboard'), actions: [
            IconButton(
                tooltip: 'Refresh shop',
                onPressed:
                    plan.isLoading ? null : () => ref.invalidate(_subscription),
                icon: const Icon(Icons.refresh))
          ]),
          body: plan.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, _) => GxNetworkError(
                error: error,
                title: 'Could not load shop access',
                onRetry: () => ref.invalidate(_subscription)),
            data: (data) => _body(context, data),
          ),
        );
      });

  Widget _body(BuildContext context, ShopSubscription sub) {
    final business = widget.business;
    final colors = Theme.of(context).colorScheme;
    final category = business.shopCategory ?? 'Shop';
    final url =
        sub.photos.isEmpty ? null : resolveProfileImageUrl(sub.photos.first);
    final actions = <(String, IconData, VoidCallback)>[
      if (_manage) ('Offers', Icons.local_offer_outlined, () => _hub(0)),
      ('Daily Coupons', Icons.confirmation_number_outlined, () => _hub(1)),
      ('Coupon Taken', Icons.fact_check_outlined, () => _hub(2)),
      (
        'Photos & Gallery',
        Icons.collections_outlined,
        () => _open(ShopGalleryScreen(business: business, isOperator: !_owner))
      ),
      if (_owner)
        (
          'Operators',
          Icons.group_outlined,
          () => _open(BusinessOperatorsScreen(business: business))
        ),
      (
        'Business Profile',
        Icons.storefront_outlined,
        () => _open(ShopProfileScreen(business: business, isOperator: !_owner),
            mayDelete: _owner)
      ),
      if (_owner)
        (
          'Deleted Business',
          Icons.restore_from_trash_outlined,
          () => _open(
              DeletedBusinessesScreen(shopOnly: true, currentShop: business),
              mayDelete: true)
        ),
      if (_owner) ('Enquiries', Icons.forum_outlined, () => _hub(3)),
      if (_owner)
        (
          'Shop plans',
          Icons.workspace_premium_outlined,
          () => _open(ShopSubscriptionScreen(business: business))
        ),
    ];
    return RefreshIndicator(
      onRefresh: () => ref.refresh(_subscription.future),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.bottomCenter,
              children: [
                Container(
                  margin: const EdgeInsets.only(bottom: 36),
                  height: 136,
                  width: double.infinity,
                  decoration: const BoxDecoration(
                      gradient: LinearGradient(
                          colors: [Color(0xff0A4936), Color(0xff139655)])),
                  child: url != null
                      ? Image.network(url,
                          fit: BoxFit.cover,
                          cacheWidth: 1080,
                          errorBuilder: (_, __, ___) => const _Cover())
                      : const _Cover(),
                ),
                CircleAvatar(
                    radius: 42,
                    backgroundColor: colors.surface,
                    child: CircleAvatar(
                        radius: 36,
                        backgroundColor: colors.primaryContainer,
                        child: ShopCategoryIcon(
                            category: category, color: colors.primary))),
              ]),
          Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Column(children: [
                Text.rich(
                    TextSpan(children: [
                      TextSpan(text: business.name),
                      if (business.status == 'VERIFIED')
                        WidgetSpan(
                            child: Padding(
                                padding: const EdgeInsets.only(left: 6),
                                child: Icon(Icons.lock_outline,
                                    size: 18, color: colors.primary))),
                    ]),
                    textAlign: TextAlign.center,
                    style: Theme.of(context)
                        .textTheme
                        .titleLarge
                        ?.copyWith(fontWeight: FontWeight.bold)),
                if ((business.address ?? '').isNotEmpty)
                  Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child:
                          Text(business.address!, textAlign: TextAlign.center)),
                Wrap(alignment: WrapAlignment.center, spacing: 6, children: [
                  Chip(label: Text(category)),
                  Chip(
                      label: Text(_owner
                          ? sub.current.name
                          : (_manage ? 'Manager' : 'Cashier'))),
                ]),
                const SizedBox(height: 10),
                Card(
                    margin: EdgeInsets.zero,
                    child: IntrinsicHeight(
                        child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                          _metric('Active offers', sub.liveOffers,
                              _manage ? 0 : null),
                          const VerticalDivider(
                              indent: 16, endIndent: 16, width: 1),
                          _metric("Today's coupons left", sub.couponsLeft, 1),
                          const VerticalDivider(
                              indent: 16, endIndent: 16, width: 1),
                          _metric('Pending Coupon Taken', sub.pendingClaims, 2),
                        ]))),
                const SizedBox(height: 24),
                Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Quick actions',
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold))),
                const SizedBox(height: 10),
                LayoutBuilder(builder: (context, box) {
                  final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
                  final cols =
                      (box.maxWidth / (106 * scale)).floor().clamp(1, 4);
                  final width = (box.maxWidth - 10 * (cols - 1)) / cols;
                  return Align(
                      alignment: Alignment.topLeft,
                      child: Wrap(spacing: 10, runSpacing: 10, children: [
                        for (final (label, icon, tap) in actions)
                          SizedBox(
                              width: width,
                              child: Card(
                                  margin: EdgeInsets.zero,
                                  clipBehavior: Clip.antiAlias,
                                  child: InkWell(
                                      onTap: tap,
                                      child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 6, vertical: 14),
                                          child: Column(children: [
                                            Badge(
                                                isLabelVisible:
                                                    label == 'Coupon Taken' &&
                                                        sub.pendingClaims > 0,
                                                label: Text(
                                                    '${sub.pendingClaims}'),
                                                child: CircleAvatar(
                                                    backgroundColor:
                                                        colors.primaryContainer,
                                                    child: Icon(icon,
                                                        color:
                                                            colors.primary))),
                                            const SizedBox(height: 8),
                                            ConstrainedBox(
                                                constraints: BoxConstraints(
                                                    minHeight: 36 * scale),
                                                child: Center(
                                                    child: Text(label,
                                                        textAlign:
                                                            TextAlign.center,
                                                        style: const TextStyle(
                                                            fontWeight:
                                                                FontWeight.w600,
                                                            fontSize: 14,
                                                            height: 1.22)))),
                                          ]))))),
                      ]));
                }),
              ])),
        ],
      ),
    );
  }

  Widget _metric(String label, int value, int? tab) => Expanded(
      child: InkWell(
          onTap: tab == null ? null : () => _hub(tab),
          child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 16),
              child: Column(children: [
                Text('$value',
                    style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        color: Theme.of(context).colorScheme.primary)),
                Text(label,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w600)),
              ]))));
}

class _Cover extends StatelessWidget {
  const _Cover();
  @override
  Widget build(BuildContext context) => const Align(
      alignment: Alignment(.78, 0),
      child: Icon(Icons.storefront_outlined, color: Colors.white24, size: 108));
}
