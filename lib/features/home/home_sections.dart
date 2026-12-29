import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:carousel_slider/carousel_slider.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import '../../repositories/matching_repository.dart';
import '../jobs/pending_payments_screen.dart';
import '../../theme.dart';
import '../../repositories/advertisement_repository.dart';
import '../../repositories/cities_repository.dart'; // currentCityProvider
import '../../repositories/business_repository.dart';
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
import 'advertisement_card.dart';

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
              onTap: () => _push(
                  context,
                  service == null
                      ? const RentalsCatalogScreen()
                      : BookServicesSplitScreen(initialService: service)),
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

final _cityDeals = FutureProvider.autoDispose
    .family<List<DealEntry>, String?>((ref, cityId) async {
  final entries = await ref
      .watch(masterEntriesRepositoryProvider)
      .getByType('DEAL', cityId: cityId);
  return entries.map((e) => DealEntry.fromMap(e.toMap())).toList();
});

final _shopDeals = FutureProvider.autoDispose<List<DealEntry>>((ref) async {
  Timer? timer;
  var disposed = false;
  ref.onDispose(() {
    disposed = true;
    timer?.cancel();
  });
  final posted = await ref.watch(businessRepositoryProvider).shopOffers();
  // A plan can expire before the offer itself. Refresh the shop portion
  // of the feed at the first such boundary while the feed is on screen.
  DateTime? next;
  final now = DateTime.now();
  for (final row in posted) {
    final at = DateTime.tryParse('${row['refreshAt']}');
    if (at != null && at.isAfter(now) && (next == null || at.isBefore(next))) {
      next = at;
    }
  }
  if (!disposed && next != null) {
    timer = Timer(next.difference(now), ref.invalidateSelf);
  }
  return [
    for (final row in posted)
      DealEntry(
        id: '${row['id']}',
        title: '${row['title'] ?? 'Offer'}',
        code: '${row['code'] ?? ''}',
        subtitle: row['businessName']?.toString(),
        discount: row['discount']?.toString(),
        category: row['category']?.toString(),
        requiresClaim: row['claimMode'] == 'CLAIM',
        endsAt: DateTime.tryParse('${row['endsAt'] ?? ''}'),
      ),
  ];
});

typedef DealsFeed = ({List<DealEntry> items, bool incomplete});

/// Fetch both sources independently. A failed source must never turn a
/// partially loaded category into a claim that there are no offers.
final dealsProvider = Provider.autoDispose<AsyncValue<DealsFeed>>((ref) {
  final city = ref.watch(currentCityProvider);
  final cityDeals = ref.watch(_cityDeals(city?.id));
  final shopDeals = ref.watch(_shopDeals);
  final sources = [cityDeals, shopDeals];
  if (sources.any((s) => !s.hasValue && !s.hasError)) {
    return const AsyncLoading();
  }
  final items = [...?cityDeals.value, ...?shopDeals.value];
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

/// Targeted posters share Today's Offers with the original deal cards.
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
    final breakpoint = hasPosters ? 640 : 370;
    final columns =
        count == 1 || constraints.maxWidth < breakpoint * scale ? 1 : 2;
    final scrolls = count > columns;
    // Size every slide from the viewport, independently of the active image.
    final viewportWidth = constraints.maxWidth - _padding.horizontal;
    final cardWidth = viewportWidth / columns - 2 * OfferPoster.cardInset;
    final imageHeight = hasPosters ? cardWidth / OfferPoster.aspectRatio : 88.0;
    // Reserve one caption height across the feed, including optional deal badges.
    final hasBadge =
        deals.any((d) => d.hasPoster && d.discount?.isNotEmpty == true);
    final captionHeight = deals.isEmpty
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
        onTap: () => showGxSheet(
          context,
          title: 'Offer details',
          child: SingleChildScrollView(child: ClaimDealSheet(deal: deal)),
        ),
        child: Material(
          color: context.gx.card,
          clipBehavior: Clip.antiAlias,
          borderOnForeground: false,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: context.gx.border),
            borderRadius: deal.hasPoster
                ? const BorderRadius.vertical(bottom: Radius.circular(16))
                : BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (deal.hasPoster)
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
              // ── Text body ──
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

class ClaimDealSheet extends ConsumerStatefulWidget {
  final DealEntry deal;
  const ClaimDealSheet({super.key, required this.deal});

  @override
  ConsumerState<ClaimDealSheet> createState() => _ClaimDealSheetState();
}

class _ClaimDealSheetState extends ConsumerState<ClaimDealSheet> {
  Map<String, dynamic>? _claim;
  String? _error;
  bool _loading = false;
  bool _available = true;
  int? _balance;
  Razorpay? _gateway;
  String? _orderId;

  @override
  void initState() {
    super.initState();
    if (widget.deal.requiresClaim) _refresh();
  }

  @override
  void dispose() {
    _gateway?.clear();
    super.dispose();
  }

  Future<void> _refresh({String? notice}) async {
    setState(() {
      _loading = true;
      _error = notice;
    });
    final repo = ref.read(businessRepositoryProvider);
    try {
      final (balance, coupons) = await (
        repo.shopCoinBalance(),
        repo.shopOfferClaims(),
      ).wait;
      if (!mounted) return;
      final id = widget.deal.id;
      final claim = coupons.where((c) => c['offerId'] == id).firstOrNull;
      // Issued coupons remain valid even when new claims have been paused.
      final available = claim != null ||
          (await repo.shopOffers(offerId: id))
              .any((offer) => offer['id'] == id && offer['claimMode'] == 'CLAIM');
      if (mounted) {
        setState(() {
          _balance = balance;
          _claim = claim;
          _available = available;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _balance = null;
          _error = notice ?? 'Could not load your coupon or shop coins. Try again.';
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _paid(PaymentSuccessResponse response) async {
    if (!mounted) return;
    String? notice;
    try {
      final order = response.orderId;
      final payment = response.paymentId;
      if (order == null || order != _orderId || payment == null) {
        throw StateError('Missing payment reference');
      }
      final status = await ref.read(matchingRepositoryProvider)
          .verifyPayment(order, payment);
      if (status != 'CREDITED') notice = paymentStateMessage(status);
    } catch (_) {
      notice = 'Check Pending payments to confirm this purchase before paying again.';
    }
    if (mounted) await _refresh(notice: notice);
  }

  Future<void> _buyCoins() async {
    if (_loading) return;
    // Refresh again just before checkout in case the last coupon sold
    // or a pending payment was credited while this sheet was open.
    await _refresh();
    final balance = _balance;
    if (!mounted || !_available || _claim != null || balance == null || balance >= 2) return;
    setState(() => _loading = true);
    try {
      final repo = ref.read(businessRepositoryProvider);
      final order = await repo.createShopCoinOrder();
      if (!mounted) return;
      _orderId = order['orderId'] as String?;
      if (_orderId == null || order['amount'] != 200 ||
          order['currency'] != 'INR' || order['keyId'] == null) {
        throw StateError('The shop coin checkout changed.');
      }
      _gateway ??= Razorpay()
        ..on(Razorpay.EVENT_PAYMENT_SUCCESS, _paid)
        ..on(Razorpay.EVENT_PAYMENT_ERROR, (PaymentFailureResponse _) {
          if (mounted) _refresh(notice: 'Payment interrupted. Check Pending payments.');
        })
        ..on(Razorpay.EVENT_EXTERNAL_WALLET, (_) {
          if (mounted) _refresh(notice: 'Check Pending payments to confirm this purchase.');
        });
      _gateway!.open({
        'key': order['keyId'],
        'order_id': _orderId,
        'amount': order['amount'],
        'currency': 'INR',
        'name': 'Gixbee',
        'description': '2 shop coupon coins',
      });
    } catch (_) {
      if (mounted) await _refresh(notice: 'Could not open checkout. Check Pending payments before trying again.');
    }
  }

  Future<void> _claimOffer() async {
    if (_loading) return;
    setState(() {
      _error = null;
      _loading = true;
    });
    try {
      final claim = await ref
          .read(businessRepositoryProvider)
          .claimShopOffer(widget.deal.id);
      if (mounted) setState(() => _claim = claim);
    } catch (error) {
      final body = error is DioException ? error.response?.data : null;
      if (mounted) {
        setState(() {
          _error = body is Map && body['message'] is String
              ? body['message'] as String
              : 'Could not claim this offer. Try again.';
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final deal = widget.deal;
    final claimedCode = _claim?['code'] as String?;
    final code = deal.requiresClaim ? claimedCode : deal.code;
    final status = _claim?['status'];
    final inactive = status != null && status != 'ACTIVE';
    final endsAt =
        (DateTime.tryParse('${_claim?['endsAt'] ?? ''}') ?? deal.endsAt)
            ?.toLocal();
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
          Text(deal.discount!, textAlign: TextAlign.center,
              style: TextStyle(color: context.gxAccentInk,
                  fontWeight: FontWeight.w700)),
        ],
        if ((deal.description ?? '').isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(deal.description!, textAlign: TextAlign.center),
        ],
        if (!inactive && code != null && code.isNotEmpty) ...[
          const SizedBox(height: 16),
          const Text('Show this code at the store',
              textAlign: TextAlign.center),
          SelectableText(code,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineSmall),
        ],
        if (inactive)
          Text(
              switch (status) {
                'REDEEMED' => 'Coupon redeemed',
                'CANCELLED' => _claim?['coinsRefunded'] == 2
                    ? 'Coupon cancelled · 2 shop coins refunded'
                    : 'Coupon cancelled',
                _ => 'Coupon expired',
              },
              textAlign: TextAlign.center),
        if (endsAt != null && !inactive && _available)
          Text(
              'Valid until ${dates.formatMediumDate(endsAt)} at ${dates.formatTimeOfDay(TimeOfDay.fromDateTime(endsAt))}',
              textAlign: TextAlign.center),
        if (_error != null)
          Text(_error!,
              textAlign: TextAlign.center,
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
        const SizedBox(height: 16),
        if (deal.requiresClaim && _claim == null) ...[
          if (!_available)
            const Text(
              'This coupon is no longer available. Your unused coins stay in your balance.',
              textAlign: TextAlign.center,
            )
          else if (_balance != null) ...[
            Text('Your balance · $_balance shop coins',
                textAlign: TextAlign.center,
                style: TextStyle(color: context.gxAccentInk, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            const Text(
              'A claim costs 2 shop coins (₹2). The shop can cancel at the counter before expiry to return your coins. Unused coupons expire without a refund.',
              textAlign: TextAlign.center,
            ),
            if (_balance! < 2)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  'Buying coins does not reserve a coupon. If it sells out, your coins remain available for other shop coupons.',
                  textAlign: TextAlign.center,
                ),
              ),
            const SizedBox(height: 12),
          ],
          GxButton(
            label: !_available || _balance == null ? 'Refresh' : _balance! < 2
                ? 'Buy 2 shop coins · ₹2' : 'Claim for 2 shop coins',
            loading: _loading,
            onTap: _loading ? null : !_available || _balance == null ? () => _refresh()
                : _balance! < 2 ? _buyCoins : _claimOffer,
          ),
          TextButton(
            onPressed: _loading ? null : () async {
              await Navigator.push(context, MaterialPageRoute(
                builder: (_) => const PendingPaymentsScreen(),
              ));
              if (mounted) await _refresh();
            },
            child: const Text('Pending payments'),
          ),
        ] else
          GxButton(label: 'Done', onTap: () => Navigator.pop(context)),
      ],
    );
  }
}
