import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../repositories/business_repository.dart';
import '../../repositories/cities_repository.dart';
import '../../theme.dart';
import '../../shared/widgets/gx_pressable.dart';
import '../../shared/widgets/gx_sheet.dart';
import 'home_sections.dart';
import 'offer_categories.dart';
import 'shop_directory_screen.dart';

class TodaysOffersScreen extends ConsumerStatefulWidget {
  const TodaysOffersScreen({super.key, this.initialCategory});

  /// Chip id such as `Jewellery`, or `All`.
  final String? initialCategory;

  @override
  ConsumerState<TodaysOffersScreen> createState() => _TodaysOffersScreenState();
}

class _TodaysOffersScreenState extends ConsumerState<TodaysOffersScreen> {
  late String _selectedTab;

  List<String> get _tabs =>
      ['All', ...offerCategories.map((category) => category.chip)];

  @override
  void initState() {
    super.initState();
    final initial = widget.initialCategory;
    OfferCategory? match;
    if (initial != null && initial != 'All') {
      for (final category in offerCategories) {
        if (category.id == initial || category.chip == initial) {
          match = category;
          break;
        }
      }
    }
    _selectedTab = match?.chip ?? 'All';
  }

  @override
  Widget build(BuildContext context) {
    final dealsAsync = ref.watch(dealsProvider);
    
    return Scaffold(
      backgroundColor: context.gx.bg,
      body: SafeArea(
        child: Column(
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Row(
                children: [
                  IconButton(
                    icon: Icon(Icons.arrow_back_rounded, color: context.gx.ink),
                    onPressed: () => Navigator.pop(context),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      "Today's Offers",
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: context.gx.ink,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'My coupons',
                    icon: const Icon(Icons.confirmation_number_outlined),
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const _MyCouponsScreen()),
                    ),
                  ),
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: context.gx.card2,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: context.gx.border),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.location_on_rounded, size: 14, color: context.gx.accentSoft),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              ref.watch(currentCityProvider)?.name ?? 'All cities',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: context.gx.ink),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(Icons.keyboard_arrow_down_rounded, size: 14, color: context.gx.ink.withValues(alpha: 0.54)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            
            // Tabs
            SizedBox(
              height: 40,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: _tabs.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final tab = _tabs[index];
                  final isSelected = tab == _selectedTab;
                  return GxPressable(
                    onTap: () {
                      final category = offerCategoryByChip(tab);
                      if (category != null && category.isDirectory) {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) =>
                                ShopDirectoryScreen(category: category),
                          ),
                        );
                        return;
                      }
                      setState(() => _selectedTab = tab);
                    },
                    child: Container(
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      decoration: BoxDecoration(
                        color: isSelected ? Colors.white : context.gx.card2,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: isSelected ? Colors.white : context.gx.border,
                        ),
                      ),
                      child: Text(
                        tab,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                          color: isSelected ? Colors.black : context.gx.ink,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            
            const SizedBox(height: 16),
            
            // List
            Expanded(
              child: dealsAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (_, __) => const Center(child: Text('Failed to load offers')),
                data: (feed) {
                  final visible = feed.items
                      .where((deal) =>
                          matchesOfferCategory(deal.category, _selectedTab))
                      .toList();
                  if (visible.isEmpty) {
                    return Center(
                      child: Text(feed.incomplete
                          ? 'Could not load all offers in this category'
                          : 'No offers in this category'),
                    );
                  }
                  return ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                    itemCount: visible.length + (feed.incomplete ? 1 : 0),
                    separatorBuilder: (_, __) => const SizedBox(height: 16),
                    itemBuilder: (context, index) {
                      if (feed.incomplete && index == 0) {
                        return const Text('Some offers could not be loaded.');
                      }
                      final deal = visible[index - (feed.incomplete ? 1 : 0)];
                      return _OfferListItem(deal: deal);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OfferListItem extends StatelessWidget {
  final DealEntry deal;
  const _OfferListItem({required this.deal});

  @override
  Widget build(BuildContext context) {
    return GxPressable(
      onTap: () {
        showGxSheet(
          context,
          title: 'Offer details',
          child: SingleChildScrollView(child: ClaimDealSheet(deal: deal)),
        );
      },
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: context.gx.card2,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: context.gx.border),
        ),
        child: Row(
          children: [
            Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(
                color: context.gx.accentSoft.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(Icons.local_offer_rounded, color: context.gx.accentSoft, size: 24),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    deal.subtitle ?? 'Gixbee Partner',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: context.gx.ink),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    deal.title,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: GixbeeTheme.accentGold),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFF22C55E).withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text('Verified', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFF22C55E))),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

final _myCouponsProvider = FutureProvider.autoDispose((ref) {
  return ref.watch(businessRepositoryProvider).shopOfferClaims();
});

final _shopCoinsProvider = FutureProvider.autoDispose((ref) {
  return ref.watch(businessRepositoryProvider).shopCoinBalance();
});

class _MyCouponsScreen extends ConsumerWidget {
  const _MyCouponsScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final coupons = ref.watch(_myCouponsProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('My coupons'),
        actions: [
          if (ref.watch(_shopCoinsProvider).value case final int balance)
            Text('$balance shop coins',
                style: TextStyle(color: context.gxAccentInk, fontWeight: FontWeight.bold)),
          IconButton(
            tooltip: 'Refresh coupons and balance',
            icon: const Icon(Icons.refresh),
            onPressed: () {
              ref.invalidate(_shopCoinsProvider);
              ref.invalidate(_myCouponsProvider);
            },
          ),
        ],
      ),
      body: coupons.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, __) => Center(
          child: TextButton(
            onPressed: () => ref.invalidate(_myCouponsProvider),
            child: const Text('Could not load coupons. Try again'),
          ),
        ),
        data: (items) => items.isEmpty
            ? const Center(child: Text('No coupons claimed yet'))
            : RefreshIndicator(
                onRefresh: () {
                  ref.invalidate(_shopCoinsProvider);
                  return ref.refresh(_myCouponsProvider.future);
                },
                child: ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemCount: items.length,
                  itemBuilder: (context, index) {
                    final coupon = items[index];
                    final status = switch (coupon['status']) {
                      'REDEEMED' => 'Redeemed',
                      'CANCELLED' => 'Cancelled',
                      'EXPIRED' => 'Expired',
                      _ => 'Active',
                    };
                    final refunded = coupon['coinsRefunded'] as int? ?? 0;
                    return Card(
                      margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                      child: ListTile(
                        title: Text('${coupon['offerTitle']}'),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('${coupon['businessName']} · $status'),
                            if (coupon['serviceDate'] != null)
                              Text('${coupon['serviceDate']} · IST'),
                            if (coupon['offerSummary'] case final String summary)
                              Text(summary),
                            if (coupon['exclusionNote'] case final String terms)
                              Text(terms),
                            if (status == 'Active')
                              SelectableText('${coupon['code']}',
                                style: TextStyle(color: context.gxAccentInk,
                                    fontWeight: FontWeight.bold)),
                            if (refunded > 0)
                              Text('$refunded shop coins refunded',
                                  style: TextStyle(color: context.gxAccentInk)),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
      ),
    );
  }
}
