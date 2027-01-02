import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../repositories/business_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/widgets/shop_gallery.dart';
import '../../theme.dart';
import '../business/shop_category_icon.dart';
import 'offer_categories.dart';
import 'shop_coupons.dart';
import 'shop_directory_screen.dart';
import 'shop_discovery.dart';

// Preview the shop at its registered location without changing the customer's
// Home pin or the district selected in Offers Near You.
final _listingPreview = FutureProvider.autoDispose
    .family<ShopDiscovery, Business>((ref, business) async {
  final result = await ref.watch(businessRepositoryProvider).discoverShops(
        businessId: business.id,
        locationId: business.locationId,
        cityId: business.cityId,
        hasPin: true,
      );
  return ShopDiscovery.fromJson(result);
});

class ShopOffersDetail extends ConsumerStatefulWidget {
  const ShopOffersDetail({
    super.key,
    required this.businessId,
    this.showCoupons = false,
  }) : _preview = null;

  ShopOffersDetail.preview(Business shop, {super.key})
      : businessId = shop.id,
        showCoupons = false,
        _preview = shop;

  final String businessId;
  final bool showCoupons;
  final Business? _preview;

  @override
  ConsumerState<ShopOffersDetail> createState() => _ShopOffersDetailState();
}

class _ShopOffersDetailState extends ConsumerState<ShopOffersDetail> {
  final _scroll = ScrollController();
  final _header = GlobalKey();
  late bool _coupons = widget.showCoupons;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _select(bool coupons) {
    // Changing tabs from the bottom of a long list should show the first offer.
    final height = _header.currentContext?.size?.height;
    if (height != null && _scroll.offset > height) _scroll.jumpTo(height);
    setState(() => _coupons = coupons);
  }

  Future<void> _openCoupons(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
    // "Back to offers" can also remove this route. Only refresh a shop
    // that became visible again, after the navigation stack has settled.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        refreshShopCustomer(ref);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final preview = widget._preview;
    final provider =
        preview == null ? shopDiscoveryProvider : _listingPreview(preview);
    final market = ref.watch(provider);
    return Scaffold(
      backgroundColor: context.gx.bg,
      appBar: AppBar(
        title: Text(preview == null ? 'Offers' : 'Listing preview'),
        actions: [
          if (preview == null)
            IconButton(
              tooltip: 'My coupons',
              onPressed: () => _openCoupons(const MyCouponsScreen()),
              icon: const Icon(Icons.confirmation_number_outlined),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: market.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, __) => Center(
            child: TextButton.icon(
              icon: const Icon(Icons.refresh),
              label: const Text('Could not load offers. Retry'),
              onPressed: () => ref.invalidate(provider),
            ),
          ),
          data: (data) {
            final shop =
                data.shops.where((s) => s.id == widget.businessId).firstOrNull;
            if (shop == null) {
              return const Center(
                  child: Text('This business is no longer listed here.'));
            }
            final batches = shop.liveBatches.toList();
            final venue = switch (shopCategory(shop.category).id) {
              'Hospital' || 'Hospitals' => 'Hospital',
              'Dental' || 'Labs' || 'Medical' => 'Clinic',
              'Fitness' => 'Gym',
              'Study Abroad' => 'Centre',
              'Tailoring' => 'Tailor',
              _ => 'Shop',
            };
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: RefreshIndicator(
                  onRefresh: () async {
                    if (preview == null) return reloadShopCustomer(ref);
                    ref.invalidate(provider);
                    await ref
                        .read(provider.future)
                        .then<void>((_) {}, onError: (_) {});
                  },
                  child: CustomScrollView(
                    controller: _scroll,
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      SliverToBoxAdapter(
                        child: Padding(
                          key: _header,
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                          child: _ShopHeader(shop, preview: preview != null),
                        ),
                      ),
                      PinnedHeaderSliver(
                        child: Container(
                          color: context.gx.bg,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 8),
                          child: IntrinsicHeight(
                            child: Row(
                                spacing: 8,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _tab(false, Icons.sell_outlined,
                                      '$venue offers (${shop.walkIns.length})'),
                                  _tab(true, Icons.confirmation_number_outlined,
                                      'Daily coupons (${batches.length})'),
                                ]),
                          ),
                        ),
                      ),
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                        sliver: _coupons
                            ? SliverToBoxAdapter(
                                child: _CouponList(shop, batches, _openCoupons,
                                    preview: preview != null))
                            : _walkIns(shop, venue),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _tab(bool coupons, IconData icon, String title) {
    final selected = _coupons == coupons;
    return Expanded(
      child: Semantics(
        selected: selected,
        child: OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: selected ? context.gx.onAccent : context.gx.ink,
            backgroundColor:
                selected ? GixbeeTheme.greenAction : context.gx.card,
            side: BorderSide(
                color: selected ? GixbeeTheme.greenAction : context.gx.border),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          ),
          onPressed: () => _select(coupons),
          icon: Icon(icon, size: 16),
          label: Text(title,
              textAlign: TextAlign.center,
              style:
                  const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        ),
      ),
    );
  }

  Widget _walkIns(NearbyShop shop, String venue) => SliverList.list(children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
              color: context.gxSuccessSurface,
              borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            Icon(Icons.info_outline, size: 18, color: context.gxSuccessInk),
            const SizedBox(width: 8),
            const Expanded(
                child: Text(
                    'Visit directly and mention the offer at billing. No GX code or coins required.')),
          ]),
        ),
        if (shop.walkIns.isEmpty)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Text(
                'No walk-in offers available today. Check daily coupons.',
                textAlign: TextAlign.center),
          ),
        for (final offer in shop.walkIns)
          _WalkInCard(offer, venue, key: ValueKey(offer['id'])),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () => _select(true),
          icon: const Icon(Icons.arrow_forward, size: 18),
          iconAlignment: IconAlignment.end,
          label: const Text('View daily coupons'),
        ),
      ]);
}

class _ShopHeader extends StatelessWidget {
  const _ShopHeader(this.shop, {required this.preview});
  final NearbyShop shop;
  final bool preview;

  @override
  Widget build(BuildContext context) {
    final place = shop.place;
    final category = shopCategory(shop.category);
    final photos =
        (place['photos'] as List? ?? const []).whereType<String>().toList();
    final phone = place['phone']?.toString().trim() ?? '';
    final hours = place['openingHours']?.toString().trim() ?? '';
    final green = context.gxSuccessInk;
    Widget line(IconData icon, String label) => Row(children: [
          Icon(icon, color: context.gxMutedInk, size: 16),
          const SizedBox(width: 8),
          Expanded(
              child: Text(label,
                  style: TextStyle(color: context.gxMutedInk, fontSize: 13))),
        ]);

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 4),
      decoration: BoxDecoration(
        color: context.gx.card,
        border: Border.all(color: context.gx.border),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (photos.isNotEmpty) ...[
          ShopGallery(photos: photos),
          const SizedBox(height: 12),
        ],
        Row(children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
                color: context.gxSuccessSurface,
                borderRadius: BorderRadius.circular(14)),
            child: ShopCategoryIcon(category: category.id, color: green),
          ),
          const SizedBox(width: 12),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(shop.name,
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 19)),
                Text(shopCategoryLabel(category.id),
                    style: TextStyle(color: context.gxMutedInk)),
              ])),
        ]),
        if (shop.location.isNotEmpty) ...[
          const SizedBox(height: 10),
          line(Icons.location_on_outlined, shop.location),
        ],
        const SizedBox(height: 8),
        line(Icons.access_time, hours.isEmpty ? 'Hours on request' : hours),
        if (phone.isNotEmpty) ...[
          const SizedBox(height: 8),
          line(Icons.phone_outlined, phone),
        ],
        if (preview)
          const SizedBox(height: 10)
        else
          TextButton.icon(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) =>
                  ShopEnquiryScreen(category: category, place: place),
            )),
            icon: const Icon(Icons.chat_bubble_outline, size: 16),
            label: const Text('Send enquiry'),
          ),
      ]),
    );
  }
}

class _WalkInCard extends StatelessWidget {
  const _WalkInCard(this.offer, this.venue, {super.key});
  final Map<String, dynamic> offer;
  final String venue;

  String get _validity {
    final start = DateTime.tryParse('${offer['validFrom']}');
    final end = DateTime.tryParse('${offer['validUntil']}');
    final expires = DateTime.tryParse('${offer['endsAt']}')
        ?.toUtc()
        .add(const Duration(hours: 5, minutes: 30));
    final date = DateFormat('d MMM yyyy');
    if (expires != null && (offer['kind'] == 'FLASH' || end == null)) {
      return "Until ${DateFormat('d MMM, h:mm a').format(expires)} IST";
    }
    if (start != null && end != null) {
      return '${date.format(start)} – ${date.format(end)}';
    }
    if (end != null) return 'Until ${date.format(end)}';
    if (start != null) return 'From ${date.format(start)}';
    return 'Ongoing until paused';
  }

  @override
  Widget build(BuildContext context) {
    final title = '${offer['title']}';
    final summary =
        '${offer['offerSummary'] ?? offer['discount'] ?? ''}'.trim();
    final terms = '${offer['exclusionNote'] ?? ''}'.trim();
    final code = '${offer['code'] ?? ''}'.trim();
    final green = context.gxSuccessInk;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.gx.card,
        border: Border.all(color: context.gx.border),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(
              color: context.gxSuccessSurface,
              borderRadius: BorderRadius.circular(14)),
          child: Text('$venue offer',
              style: TextStyle(
                  color: green, fontWeight: FontWeight.w600, fontSize: 12)),
        ),
        const SizedBox(height: 10),
        Text(title,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
        if (summary.isNotEmpty && summary != title)
          Text(summary,
              style: TextStyle(
                  fontSize: 19, fontWeight: FontWeight.w700, color: green)),
        const SizedBox(height: 6),
        Text(_validity,
            style: TextStyle(color: context.gxMutedInk, fontSize: 13)),
        if (code.isNotEmpty) SelectableText('Offer code · $code'),
        if (terms.isNotEmpty)
          Material(
            type: MaterialType.transparency,
            child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              dense: true,
              expandedAlignment: Alignment.centerLeft,
              title: const Text('Offer terms'),
              children: [Text(terms)],
            ),
          ),
      ]),
    );
  }
}

class _CouponList extends ConsumerWidget {
  const _CouponList(this.shop, this.batches, this.open,
      {required this.preview});
  final bool preview;

  final NearbyShop shop;
  final List<Map<String, dynamic>> batches;
  final ValueChanged<Widget> open;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final coupons = preview
        ? const AsyncData<List<Map<String, dynamic>>>([])
        : ref.watch(customerCouponsProvider);
    return coupons.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (_, __) => TextButton.icon(
        onPressed: () => ref.invalidate(customerCouponsProvider),
        icon: const Icon(Icons.refresh),
        label: const Text('Could not check your coupons. Retry'),
      ),
      data: (claims) {
        final today = shopTodayIst();
        final atShop = claims.where((c) => c['businessId'] == shop.id);
        // A redeemed pass also fills the customer's daily slot. Keep the
        // original ticket accessible even if the shop paused its batch.
        final pass = atShop
            .where((c) =>
                isActiveCoupon(c) ||
                (c['status'] == 'REDEEMED' && c['serviceDate'] == today))
            .firstOrNull;
        final cancelled = atShop
            .where((c) => c['status'] == 'CANCELLED')
            .map((c) => c['offerId'])
            .toSet();
        final owner = preview || shop.place['isOwner'] == true;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text("Today's coupon offers",
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(
                'One coupon per business per day. Show your GX code at billing.',
                style: TextStyle(color: context.gxMutedInk, fontSize: 13)),
            if (pass != null) ...[
              const SizedBox(height: 14),
              Text(
                  pass['status'] == 'REDEEMED'
                      ? 'You already redeemed a coupon here today.'
                      : 'You already have this coupon today.',
                  style: TextStyle(
                      color: context.gxSuccessInk,
                      fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              CouponTicket(offer: pass),
              const SizedBox(height: 10),
              FilledButton(
                onPressed: () =>
                    open(CouponPassScreen(claimId: pass['id'] as String)),
                child: const Text('Open coupon pass'),
              ),
            ] else if (batches.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(
                    shop.batches.isEmpty
                        ? 'No coupon today. Check the walk-in offers.'
                        : 'Claiming paused. Try again later today.',
                    textAlign: TextAlign.center),
              )
            else if (owner && !preview)
              const Text('You cannot claim coupons from your own business.'),
            for (final batch in batches)
              if (batch['id'] != pass?['offerId']) ...[
                const SizedBox(height: 16),
                CouponTicket(offer: batch, preview: true, showStock: true),
                if (cancelled.contains(batch['id']))
                  const Text('This coupon was cancelled.')
                else if (pass == null &&
                    !owner &&
                    (batch['available'] as int? ?? 0) > 0) ...[
                  const SizedBox(height: 10),
                  FilledButton(
                    onPressed: () => open(DailyCouponClaim(offer: batch)),
                    child: const Text('Claim coupon · 2 coins'),
                  ),
                ],
              ],
          ],
        );
      },
    );
  }
}
