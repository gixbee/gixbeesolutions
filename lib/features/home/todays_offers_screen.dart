import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/cities_repository.dart';
import '../../shared/widgets/gx_sheet.dart';
import '../../theme.dart';
import '../business/shop_category_icon.dart';
import 'home_sections.dart';
import 'offer_categories.dart';
import 'shop_coupons.dart';
import 'shop_discovery.dart';
import 'shop_offers_detail.dart';

part 'shop_browser.dart';

const _offersRoute = '/offers-near-you';

void openNearbyOffers(BuildContext context) {
  Navigator.of(context).push(MaterialPageRoute(
    settings: const RouteSettings(name: _offersRoute),
    builder: (_) => const TodaysOffersScreen(),
  ));
}

// A featured Home card can bypass the category browser entirely.
void backToNearbyOffers(BuildContext context) {
  final navigator = Navigator.of(context);
  var found = false;
  navigator.popUntil((route) {
    found = route.settings.name == _offersRoute;
    return found || route.isFirst;
  });
  if (!found) openNearbyOffers(navigator.context);
}

void _open(BuildContext context, Widget screen) {
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
}

class TodaysOffersScreen extends ConsumerStatefulWidget {
  const TodaysOffersScreen({super.key, this.initialCategory});

  // Plan an Event can enter directly on a particular business category.
  final String? initialCategory;

  @override
  ConsumerState<TodaysOffersScreen> createState() => _OffersState();
}

class _OffersState extends ConsumerState<TodaysOffersScreen> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _browse([String? category]) {
    FocusManager.instance.primaryFocus?.unfocus();
    _open(
        context,
        _ShopBrowser(
            category: category, query: category == null ? '' : _query));
  }

  @override
  Widget build(BuildContext context) {
    final initial = widget.initialCategory;
    if (initial != null && initial != 'All') {
      return _ShopBrowser(
          category: shopCategory(initial).id, showDistrictPicker: true);
    }

    final discovery = ref.watch(shopDiscoveryProvider);
    final data = discovery.isReloading ? null : discovery.value;
    final grouped = <String, List<NearbyShop>>{};
    if (data != null) {
      for (final shop in data.shops.where((s) => _matches(s, _query))) {
        (grouped[shop.category] ??= []).add(shop);
      }
    }
    final groups = grouped.keys.toList()
      ..sort((a, b) => shopCategoryLabel(a).compareTo(shopCategoryLabel(b)));
    return Scaffold(
      backgroundColor: context.gx.bg,
      appBar: AppBar(
        title: const Text('Offers Near You'),
        actions: [
          IconButton(
            tooltip: 'My coupons',
            icon: const Icon(Icons.confirmation_number_outlined),
            onPressed: () => _open(context, const MyCouponsScreen()),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () => reloadShopCustomer(ref),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
            children: [
              Container(
                decoration: BoxDecoration(
                    color: context.gxSuccessSurface,
                    borderRadius: BorderRadius.circular(16)),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
                child: Row(children: [
                  _TileIcon(
                      child: Icon(Icons.local_offer_outlined,
                          color: context.gxAccentInk, size: 26)),
                  const SizedBox(width: 12),
                  Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        Text('Local Offers & Coupons',
                            style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 18,
                                color: context.gxAccentInk)),
                        const SizedBox(height: 4),
                        Text(
                            'Discover offers from nearby shops, clinics, hospitals, gyms and more.',
                            style:
                                TextStyle(fontSize: 13, color: context.gx.ink)),
                      ])),
                ]),
              ),
              const SizedBox(height: 14),
              _OfferLocation(data: data),
              const SizedBox(height: 12),
              TextField(
                controller: _search,
                textInputAction: TextInputAction.search,
                onChanged: (text) =>
                    setState(() => _query = text.trim().toLowerCase()),
                decoration: InputDecoration(
                  hintText: 'Search categories or businesses',
                  hintStyle: TextStyle(fontSize: 14, color: context.gxMutedInk),
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear search',
                          onPressed: () {
                            _search.clear();
                            setState(() => _query = '');
                          },
                          icon: const Icon(Icons.clear_rounded),
                        ),
                ),
              ),
              const SizedBox(height: 12),
              Row(children: [
                Icon(Icons.schedule_rounded,
                    size: 16, color: context.gxWarningInk),
                const SizedBox(width: 7),
                Expanded(
                    child: Text('Daily coupons expire at midnight IST.',
                        style: TextStyle(
                            color: context.gxWarningInk,
                            fontSize: 13,
                            fontWeight: FontWeight.w600))),
              ]),
              const ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: EdgeInsets.only(bottom: 12),
                leading: Icon(Icons.info_outline, size: 19),
                title: Text('How offers & coupons work',
                    style:
                        TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                children: [
                  Text(
                      'Walk-in offers: Visit directly and mention the offer before payment.\n\nDaily coupons: Claim for 2 coins, visit today and show the GX code at billing. Staff applies the benefit and confirms redemption.'),
                ],
              ),
              const _ActiveCoupons(),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                children: [
                  const Text('Browse by category',
                      style:
                          TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                  TextButton(
                    onPressed: data == null ? null : () => _browse(),
                    style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        foregroundColor: context.gxAccentInk),
                    child: const Text('View all businesses'),
                  ),
                ],
              ),
              if (discovery.hasError)
                const _DiscoveryError()
              else if (data == null)
                const LinearProgressIndicator()
              else if (groups.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Text(
                      _query.isNotEmpty
                          ? 'No matching categories or businesses.'
                          : data.districtId == null
                              ? 'Choose a district to see local offers.'
                              : 'No offers in this district yet. Choose another district.',
                      textAlign: TextAlign.center),
                )
              else ...[
                Text(
                    '${groups.length} ${groups.length == 1 ? "category" : "categories"}',
                    style: TextStyle(color: context.gxMutedInk, fontSize: 13)),
                const SizedBox(height: 10),
                LayoutBuilder(builder: (context, box) {
                  final columns = ((box.maxWidth + 10) /
                          (144 * MediaQuery.textScalerOf(context).scale(1)))
                      .floor()
                      .clamp(1, 4);
                  final width = (box.maxWidth - 10 * (columns - 1)) / columns;
                  return Wrap(spacing: 10, runSpacing: 10, children: [
                    for (final category in groups)
                      SizedBox(
                          width: width,
                          child: _CategoryCard(
                            category: category,
                            shops: grouped[category]!,
                            onTap: () => _browse(category),
                          )),
                  ]);
                }),
              ],
              _PartnerOffers(query: _query),
            ],
          ),
        ),
      ),
    );
  }
}

class _DiscoveryError extends ConsumerWidget {
  const _DiscoveryError();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(children: [
        const Text('Could not load nearby businesses.'),
        TextButton.icon(
            onPressed: () => ref.invalidate(shopDiscoveryProvider),
            icon: const Icon(Icons.refresh),
            label: const Text('Try again')),
      ]);
}

class _OfferLocation extends ConsumerWidget {
  const _OfferLocation({required this.data});
  final ShopDiscovery? data;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final coins = ref.watch(shopCoinsProvider);
    final district = data?.district;
    final manual = ref.watch(offerDistrictProvider) != null;
    final districtButton = OutlinedButton(
      style: OutlinedButton.styleFrom(
        foregroundColor: context.gx.ink,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      onPressed: data == null
          ? null
          : () async {
              final choice = await showModalBottomSheet<String>(
                context: context,
                isScrollControlled: true,
                useSafeArea: true,
                builder: (_) => _DistrictPicker(data: data!, manual: manual),
              );
              if (context.mounted && choice != null) {
                ref.read(offerDistrictProvider.notifier).state =
                    choice.isEmpty ? null : choice;
              }
            },
      child: Row(children: [
        Icon(Icons.place_outlined, size: 18, color: context.gxAccentInk),
        const SizedBox(width: 5),
        Expanded(child: Text(district?['name'] ?? 'Choose district')),
        const Icon(Icons.expand_more_rounded),
      ]),
    );
    final wallet = TextButton.icon(
      style: TextButton.styleFrom(
          backgroundColor: context.gxSuccessSurface,
          foregroundColor: context.gxAccentInk),
      onPressed: () => _open(context, const MyCouponsScreen()),
      icon: const Icon(Icons.toll_outlined, size: 18),
      label: Text(coins.hasValue
          ? '${coins.value} coins'
          : coins.hasError
              ? 'My coupons'
              : '… coins'),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Your district',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
      const SizedBox(height: 4),
      LayoutBuilder(
          builder: (context, box) =>
              box.maxWidth < 285 * MediaQuery.textScalerOf(context).scale(1)
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [districtButton, wallet])
                  : Row(children: [
                      Expanded(child: districtButton),
                      const SizedBox(width: 10),
                      wallet
                    ])),
    ]);
  }
}

class _DistrictPicker extends StatefulWidget {
  const _DistrictPicker({required this.data, required this.manual});
  final ShopDiscovery data;
  final bool manual;

  @override
  State<_DistrictPicker> createState() => _DistrictPickerState();
}

class _DistrictPickerState extends State<_DistrictPicker> {
  String query = '';

  @override
  Widget build(BuildContext context) {
    final districts = widget.data.districts
        .where((row) =>
            "${row['name']} ${row['stateName']}".toLowerCase().contains(query))
        .toList();
    return Padding(
      padding: EdgeInsets.fromLTRB(
          16, 12, 16, MediaQuery.viewInsetsOf(context).bottom),
      child: FractionallySizedBox(
          heightFactor: .85,
          child: SafeArea(
              child: Column(children: [
            Row(children: [
              const Expanded(
                  child: Text('Choose district',
                      style: TextStyle(
                          fontSize: 18, fontWeight: FontWeight.w800))),
              const CloseButton(),
            ]),
            TextField(
              decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search), hintText: 'Search districts'),
              onChanged: (v) => setState(() => query = v.trim().toLowerCase()),
            ),
            Expanded(
                child: ListView.builder(
              itemCount: districts.length + 1,
              itemBuilder: (context, i) {
                if (i == 0) {
                  return Column(children: [
                    ListTile(
                      leading: const Icon(Icons.my_location_rounded),
                      title: const Text('Use Home location'),
                      selected: !widget.manual,
                      onTap: () => Navigator.pop(context, ''),
                    ),
                    if (districts.isEmpty) const Text('No districts found.'),
                  ]);
                }
                final district = districts[i - 1];
                final selected = district['id'] == widget.data.districtId;
                return ListTile(
                  selected: selected,
                  title: Text(district['name']),
                  subtitle: Text(district['stateName'] ?? ''),
                  trailing: selected ? const Icon(Icons.check) : null,
                  onTap: () => Navigator.pop(context, district['id']),
                );
              },
            )),
          ]))),
    );
  }
}

class _ActiveCoupons extends ConsumerWidget {
  const _ActiveCoupons();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final coupons = ref.watch(customerCouponsProvider);
    final active = coupons.value?.where(isActiveCoupon).toList() ?? [];
    if (coupons.hasError) {
      return TextButton(
          onPressed: () => ref.invalidate(customerCouponsProvider),
          child: const Text('Could not load your coupons. Retry'));
    }
    if (active.isEmpty) return const SizedBox.shrink();
    final first = active.first;
    return ListTile(
      tileColor: context.gxSuccessSurface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      leading:
          Icon(Icons.confirmation_number_outlined, color: context.gxAccentInk),
      title: Text(
          '${active.length} active coupon${active.length == 1 ? "" : "s"}'),
      subtitle: Text("Open ${first['businessName']} pass"),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _open(context, CouponPassScreen(claimId: first['id'])),
    );
  }
}

// Admin promo codes are separate from a shop's daily coupon inventory.
class _PartnerOffers extends ConsumerWidget {
  const _PartnerOffers({this.category, required this.query});
  final String? category;
  final String query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(offerDistrictProvider) != null) {
      return const SizedBox.shrink();
    }
    final city = ref.watch(currentCityProvider);
    final feed = ref.watch(cityDealsProvider(city?.id));
    final items = feed.value?.where((deal) =>
        (category == null || matchesOfferCategory(deal.category, category!)) &&
        '${deal.title} ${deal.category ?? ''} ${deal.description ?? ''}'
            .toLowerCase()
            .contains(query));
    if (items == null || items.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 16),
      const Text('Partner offers',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
      for (final deal in items)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.local_offer_outlined, color: context.gxAccentInk),
          title: Text(deal.title),
          subtitle: Text(deal.description ?? deal.subtitle ?? deal.code),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => showGxSheet(context,
              title: 'Offer details',
              child: SingleChildScrollView(child: ClaimDealSheet(deal: deal))),
        ),
    ]);
  }
}
