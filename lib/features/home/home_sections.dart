import 'dart:convert';
import 'dart:math' as math;

import 'package:carousel_slider/carousel_slider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../theme.dart';
import '../../repositories/advertisement_repository.dart';
import '../../repositories/cities_repository.dart'; // currentCityProvider
import '../../shared/widgets/access_guard.dart';
import '../../repositories/master_entries_repository.dart';
import '../../repositories/worker_repository.dart'; // selectedLocationProvider
import '../../shared/widgets/gx_pressable.dart';
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_sheet.dart';
import '../../shared/widgets/gx_skeleton.dart';
import '../booking/book_services_split_screen.dart';
import '../events/makeup_customer_screen.dart';
import '../jobs/find_job_module.dart';
import '../rentals/rentals_catalog_screen.dart';
import '../../shared/media/profile_photo.dart';
import 'advertisement_card.dart';
import 'shop_coupons.dart';
import 'shop_discovery.dart';
import 'shop_offers_detail.dart';

void _push(BuildContext context, Widget screen) {
  Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
}

class PopularEventsStrip extends StatelessWidget {
  const PopularEventsStrip({super.key});

  @override
  Widget build(BuildContext context) {
    return _EventStrip(children: [
      for (final event in eventTypes)
        _EventTile(
          icon: event.icon,
          title: event.label,
          onTap: () => _push(
              context, BookServicesSplitScreen(initialEventType: event.label)),
        ),
    ]);
  }
}

class EventPackagesStrip extends StatelessWidget {
  const EventPackagesStrip({super.key});

  @override
  Widget build(BuildContext context) {
    const cards = [
      (Icons.location_city_rounded, 'Marriage halls', 'Hall'),
      (Icons.restaurant_rounded, 'Catering', 'Catering'),
      (Icons.photo_camera_rounded, 'Photography', 'Photography'),
      (Icons.auto_awesome_rounded, 'Decoration', 'Decor'),
      (Icons.handyman_rounded, 'Rentals', null),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 12),
          child: Semantics(
              header: true,
              child: Text('Event Packages',
                  style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: context.gx.ink))),
        ),
        _EventStrip(children: [
          for (final (icon, title, service) in cards)
            _EventTile(
              icon: icon,
              title: title,
              onTap: () => service == null
                  ? RentalsCatalogScreen.open(context)
                  : _push(context, BookServicesSplitScreen(initialService: service)),
            ),
          _EventTile(
            icon: Icons.brush_rounded,
            title: 'Makeup',
            onTap: () => _push(context, MakeupCustomerSearchScreen.standalone()),
          ),
        ]),
      ],
    );
  }
}

class _EventStrip extends StatelessWidget {
  const _EventStrip({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: IntrinsicHeight(
        child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: children),
      ),
    );
  }
}

class _EventTile extends StatelessWidget {
  const _EventTile(
      {required this.icon, required this.title, required this.onTap});
  final IconData icon;
  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: GxPressable(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minWidth: 114),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: BoxDecoration(
            color: context.gx.card,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: context.gx.border),
          ),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 23, color: context.gxAccentInk),
            const SizedBox(height: 10),
            Text(title,
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: context.gx.ink)),
          ]),
        ),
      ),
    );
  }
}

// ── Today's Deals (backed by /master-entries?type=DEAL) ───────────────────
class DealEntry {
  final String id;
  final String title;
  final String code;
  final String? subtitle;
  final String? discount;
  final String? description;
  final String? imageUrl;
  final double? lat;
  final double? lng;
  final String? category;
  final String? businessId;
  final bool requiresClaim;
  final DateTime? endsAt;

  bool get hasPoster => imageUrl?.isNotEmpty == true;

  const DealEntry({
    required this.id,
    required this.title,
    required this.code,
    this.subtitle,
    this.discount,
    this.description,
    this.imageUrl,
    this.lat,
    this.lng,
    this.category,
    this.businessId,
    this.requiresClaim = false,
    this.endsAt,
  });

  factory DealEntry.fromMap(Map<String, dynamic> map) {
    final rawValue = (map['value'] as String? ?? '').trim();
    String code = rawValue;
    String? discount;
    String? description;
    String? imageUrl;
    double? lat;
    double? lng;
    String? jsonCategory;
    // Rich offers — admin master `value` as JSON:
    //   {"code":"FIT20","discount":"20% OFF","description":"20% OFF on
    //    Memberships","imageUrl":"https://…","lat":8.51,"lng":76.94}
    // Plain-string values remain supported as just the promo code, so
    // existing DEAL entries keep working unchanged.
    if (rawValue.startsWith('{')) {
      try {
        final j = jsonDecode(rawValue) as Map<String, dynamic>;
        code = '${j['code'] ?? ''}';
        discount = j['discount']?.toString();
        description = j['description']?.toString();
        imageUrl = j['imageUrl']?.toString();
        lat = double.tryParse('${j['lat'] ?? ''}');
        lng = double.tryParse('${j['lng'] ?? ''}');
        jsonCategory = j['category']?.toString();
      } catch (_) {
        // not JSON after all — treat rawValue as the code
      }
    }
    // Simple entries can carry the image in the `icon` column instead.
    final icon = map['icon'] as String?;
    if (imageUrl == null && icon != null && icon.startsWith('http')) {
      imageUrl = icon;
    }
    return DealEntry(
      id: map['id'] as String,
      title: map['label'] as String? ?? 'Offer',
      code: code,
      subtitle: map['category'] as String?,
      discount: discount,
      description: description,
      imageUrl: imageUrl,
      lat: lat,
      lng: lng,
      category: (map['category'] as String?)?.trim().isNotEmpty == true
          ? map['category'] as String
          : jsonCategory,
    );
  }
}

final cityDealsProvider = FutureProvider.autoDispose
    .family<List<DealEntry>, String?>((ref, cityId) async {
  final entries = await ref
      .watch(masterEntriesRepositoryProvider)
      .getByType('DEAL', cityId: cityId);
  return entries.map((e) => DealEntry.fromMap(e.toMap())).toList();
});

// One Home slide per business. Individual offers and coupon batches live
// on the shop page, even when several share a title.
List<DealEntry> _featuredShops(ShopDiscovery discovery) => [
      for (final shop in discovery.shops)
        if (shop.walkIns.isNotEmpty || shop.available > 0)
          DealEntry(
            id: shop.id,
            businessId: shop.id,
            title: shop.name,
            code: '',
            description: shop.teaser,
            category: shop.category,
            imageUrl: resolveProfileImageUrl((shop.place['photos'] as List?)
                ?.whereType<String>()
                .firstOrNull),
          ),
    ];

typedef DealsFeed = ({List<DealEntry> items, bool incomplete});

/// Fetch both sources independently. A failed source must never turn a
/// partially loaded category into a claim that there are no offers.
final dealsProvider = Provider.autoDispose<AsyncValue<DealsFeed>>((ref) {
  final city = ref.watch(currentCityProvider);
  final cityDeals = ref.watch(offerDistrictProvider) == null
      ? ref.watch(cityDealsProvider(city?.id))
      : const AsyncData<List<DealEntry>>([]);
  final shopDeals = ref.watch(shopDiscoveryProvider).whenData(_featuredShops);
  final sources = [cityDeals, shopDeals];
  if (sources.any((s) => !s.hasValue && !s.hasError)) {
    return const AsyncLoading();
  }
  final items = [
    if (!shopDeals.isReloading) ...?shopDeals.value,
    ...?cityDeals.value
  ];
  final failed = sources.where((s) => s.hasError);
  if (failed.isNotEmpty && items.isEmpty) {
    return AsyncError(
        failed.first.error!, failed.first.stackTrace ?? StackTrace.current);
  }
  return AsyncData((items: items, incomplete: failed.isNotEmpty));
});

class DealsStrip extends ConsumerWidget {
  const DealsStrip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final deals = ref.watch(dealsProvider);
    final myLoc = ref.watch(selectedLocationProvider);
    final ads = ref.watch(homeAdvertisementsProvider);
    final items = deals.value?.items ?? const <DealEntry>[];
    if (ads.isEmpty && items.isEmpty) {
      if (deals.hasError) return const _OfferStatus('Could not load offers.');
      if (!deals.isLoading) return const _OfferStatus('No offers yet.');
      return const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: GxSkeleton(width: double.infinity, height: 196, radius: 18));
    }
    final events = ref.watch(advertisementEventsProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (deals.hasError || deals.value?.incomplete == true)
          const _OfferStatus('Some offers could not be loaded.'),
        _OffersCarousel(
          key: ValueKey((ads.map((ad) => ad.id).join(','), items.length)),
          posters: ads,
          events: events,
          deals: items,
          myLoc: myLoc,
        ),
      ],
    );
  }
}

class _OfferStatus extends StatelessWidget {
  const _OfferStatus(this.message);
  final String message;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Text(
        message,
        style: TextStyle(color: context.gx.ink.withValues(alpha: 0.62)),
      ),
    );
  }
}

/// Targeted posters share Offers Near You with the original deal cards.
class _OffersCarousel extends StatefulWidget {
  const _OffersCarousel(
      {super.key,
      required this.posters,
      required this.events,
      required this.deals,
      this.myLoc});

  final List<Advertisement> posters;
  final AdvertisementEvents events;
  final List<DealEntry> deals;
  final ({double lat, double lng, String address})? myLoc;

  @override
  State<_OffersCarousel> createState() => _OffersCarouselState();
}

class _OffersCarouselState extends State<_OffersCarousel> {
  static const _padding = EdgeInsets.symmetric(horizontal: 10);
  int _current = 0;

  /// Straight-line distance from the customer's picked location to the
  /// partner outlet — shown as "2.8 km away" like the mockup. Null (line
  /// hidden) when either side has no coordinates.
  double? _kmTo(DealEntry d) {
    final me = widget.myLoc;
    if (me == null || d.lat == null || d.lng == null) return null;
    const r = 6371.0;
    final dLat = (d.lat! - me.lat) * math.pi / 180;
    final dLng = (d.lng! - me.lng) * math.pi / 180;
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(me.lat * math.pi / 180) *
            math.cos(d.lat! * math.pi / 180) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return r * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: _buildCarousel);

  Widget _buildCarousel(BuildContext context, BoxConstraints constraints) {
    final deals = widget.deals;
    final count = widget.posters.length + deals.length;
    final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
    final hasPosters =
        widget.posters.isNotEmpty || deals.any((d) => d.hasPoster);
    final shopsOnly =
        widget.posters.isEmpty && deals.every((d) => d.businessId != null);
    final breakpoint = hasPosters || shopsOnly ? 640 : 370;
    final columns =
        count == 1 || constraints.maxWidth < breakpoint * scale ? 1 : 2;
    final scrolls = count > columns;
    // Size every slide from the viewport, independently of the active image.
    final viewportWidth = constraints.maxWidth - _padding.horizontal;
    final cardWidth = viewportWidth / columns - 2 * OfferPoster.cardInset;
    final imageHeight = hasPosters
        ? cardWidth / (shopsOnly ? 2 : OfferPoster.aspectRatio)
        : 88.0;
    // Reserve one caption height across the feed, including optional deal badges.
    final hasBadge =
        deals.any((d) => d.hasPoster && d.discount?.isNotEmpty == true);
    final captionHeight = shopsOnly
        ? 24 + 64 * scale
        : deals.isEmpty
            ? 18 + 56 * scale
            : 28 + 94 * scale + (hasBadge ? 10 + 14 * scale : 0);
    final cards = [
      for (final ad in widget.posters)
        AdvertisementCard(
          key: ValueKey(ad.viewId),
          ad: ad,
          events: widget.events,
        ),
      for (final deal in deals)
        _OfferCard(
            deal: deal, distanceKm: _kmTo(deal), imageHeight: imageHeight),
    ];
    return Column(
      children: [
        Padding(
            padding: _padding,
            child: CarouselSlider(
              items: cards,
              options: CarouselOptions(
                height: imageHeight + captionHeight,
                viewportFraction: 1 / columns,
                padEnds: false,
                enableInfiniteScroll: count > 2,
                autoPlay: scrolls && !MediaQuery.disableAnimationsOf(context),
                autoPlayInterval: const Duration(milliseconds: 3500),
                autoPlayAnimationDuration: const Duration(milliseconds: 650),
                autoPlayCurve: Curves.easeInOutCubic,
                pauseAutoPlayOnTouch: true,
                onPageChanged: (i, _) => setState(() => _current = i),
              ),
            )),
        if (scrolls) ...[
          const SizedBox(height: 10),
          if (count > 8)
            Text('${_current.clamp(0, count - 1) + 1} of $count',
                style: TextStyle(fontSize: 12, color: context.gxMutedInk))
          else
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (int i = 0; i < count; i++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 250),
                    margin: const EdgeInsets.symmetric(horizontal: 2.5),
                    width: i == _current ? 18 : 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: i == _current
                          ? GixbeeTheme.accentGreen
                          : context.gx.border,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
              ],
            ),
        ],
      ],
    );
  }
}

class _OfferCard extends StatelessWidget {
  const _OfferCard(
      {required this.deal, required this.imageHeight, this.distanceKm});

  final DealEntry deal;
  final double imageHeight;
  final double? distanceKm;

  @override
  Widget build(BuildContext context) {
    final discount = deal.discount;
    final badge = discount == null || discount.isEmpty
        ? null
        : Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: GixbeeTheme.greenAction,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(discount,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    color: context.gx.onAccent)),
          );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: OfferPoster.cardInset),
      child: GxPressable(
        onTap: () {
          final id = deal.businessId;
          if (id != null) {
            _push(context, ShopOffersDetail(businessId: id));
            return;
          }
          showGxSheet(
            context,
            title: 'Offer details',
            child: SingleChildScrollView(child: ClaimDealSheet(deal: deal)),
          );
        },
        child: Material(
          color: context.gx.card,
          clipBehavior: Clip.antiAlias,
          borderOnForeground: false,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: context.gx.border),
            borderRadius: deal.hasPoster && deal.businessId == null
                ? const BorderRadius.vertical(bottom: Radius.circular(16))
                : BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (deal.hasPoster && deal.businessId != null)
                SizedBox(
                    height: imageHeight,
                    child: OfferPoster(url: deal.imageUrl!))
              else if (deal.hasPoster)
                OfferPoster(url: deal.imageUrl!)
              else
                SizedBox(
                  height: imageHeight,
                  width: double.infinity,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _imageFallback(context),
                      if (badge != null)
                        Positioned(
                          top: 8,
                          right: 8,
                          left: 8,
                          child: Align(
                              alignment: Alignment.topRight, child: badge),
                        ),
                    ],
                  ),
                ),
              if (deal.businessId != null)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 6, 10, 8),
                    child: Row(children: [
                      Expanded(
                          child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(deal.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 16,
                                  color: context.gx.ink)),
                          const SizedBox(height: 4),
                          Text(deal.description!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 13, color: context.gxMutedInk)),
                        ],
                      )),
                      Icon(Icons.chevron_right_rounded,
                          color: context.gxAccentInk),
                    ]),
                  ),
                )
              else
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (deal.hasPoster && badge != null)
                          Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: badge),
                        Text(deal.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: context.gx.ink)),
                        const SizedBox(height: 3),
                        Flexible(
                          fit: deal.hasPoster ? FlexFit.loose : FlexFit.tight,
                          child: Text(
                              deal.description ?? deal.subtitle ?? deal.code,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 12,
                                  height: 1.35,
                                  color: context.gxMutedInk)),
                        ),
                        if (distanceKm != null)
                          Row(
                            children: [
                              Icon(Icons.storefront_rounded,
                                  size: 14, color: context.gxSuccessInk),
                              const SizedBox(width: 4),
                              Flexible(
                                  child: Text(
                                      '${distanceKm!.toStringAsFixed(1)} km away',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: context.gxSuccessInk))),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _imageFallback(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            context.gx.accentSoft.withValues(alpha: 0.35),
            context.gx.accent.withValues(alpha: 0.25),
          ],
        ),
      ),
      alignment: Alignment.center,
      child:
          Icon(Icons.local_offer_rounded, color: context.gxAccentInk, size: 28),
    );
  }
}

class CollegeBanner extends StatelessWidget {
  const CollegeBanner({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 22, 16, 6),
      child: Material(
        color: Color.alphaBlend(
            context.gxAccentInk.withValues(alpha: 0.08), context.gx.card),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => _push(context, const AccessGuard(
              scope: 'find_job', child: FindJobModule())),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              Icon(Icons.school_outlined, size: 28, color: context.gxAccentInk),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Starting your career?',
                          style: TextStyle(
                              color: context.gx.ink,
                              fontWeight: FontWeight.w800,
                              fontSize: 16)),
                      const SizedBox(height: 4),
                      Text('Explore job openings',
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: context.gxAccentInk)),
                    ]),
              ),
              Icon(Icons.arrow_forward_rounded,
                  color: context.gxAccentInk, size: 20),
            ]),
          ),
        ),
      ),
    );
  }
}

class ClaimDealSheet extends StatelessWidget {
  final DealEntry deal;
  const ClaimDealSheet({super.key, required this.deal});

  @override
  Widget build(BuildContext context) {
    if (deal.requiresClaim) {
      return DailyCouponClaim(embedded: true, offer: {
        'id': deal.id,
        'title': deal.title,
        'discount': deal.discount,
        'businessName': deal.subtitle,
        'businessId': deal.businessId,
        'endsAt': deal.endsAt?.toIso8601String(),
      });
    }
    final code = deal.code;
    final endsAt = deal.endsAt?.toLocal();
    final dates = MaterialLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(deal.subtitle ?? 'Gixbee Partner',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Text(deal.title, textAlign: TextAlign.center),
        if ((deal.discount ?? '').isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(deal.discount!,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: context.gxAccentInk, fontWeight: FontWeight.w700)),
        ],
        if ((deal.description ?? '').isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(deal.description!, textAlign: TextAlign.center),
        ],
        if (code.isNotEmpty) ...[
          const SizedBox(height: 16),
          const Text('Show this code at the store',
              textAlign: TextAlign.center),
          SelectableText(code,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineSmall),
        ],
        if (endsAt != null)
          Text(
              'Valid until ${dates.formatMediumDate(endsAt)} at ${dates.formatTimeOfDay(TimeOfDay.fromDateTime(endsAt))}',
              textAlign: TextAlign.center),
        const SizedBox(height: 16),
        GxButton(label: 'Done', onTap: () => Navigator.pop(context)),
      ],
    );
  }
}
