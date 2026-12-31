import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../repositories/rentals_repository.dart';
import '../../shared/widgets/dribbble_background.dart';
import '../../shared/widgets/gx_skeleton.dart';
import '../../shared/widgets/shop_gallery.dart';
import '../../theme.dart';
import 'rental_images.dart';
import 'rental_item_card.dart';
import 'rental_market.dart';

void openRentalProvider(BuildContext context, Map<String, dynamic> item) {
  final store = Map<String, dynamic>.from(item['store'] as Map? ?? {});
  store['id'] ??= item['businessId'];
  store['name'] ??= item['vendorName'];
  if (store['id'] == null) return;
  Navigator.push(context,
      MaterialPageRoute(builder: (_) => RentalStoreScreen(store: store)));
}

/// Items belonging to one nearby verified rental store.
class RentalStoreScreen extends ConsumerWidget {
  const RentalStoreScreen({super.key, required this.store});

  final Map<String, dynamic> store;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final storeId = '${store['id'] ?? ''}';
    final itemsAsync = ref.watch(rentalCatalogProvider(storeId));
    final name = '${store['name'] ?? 'Rental store'}';
    final location = '${store['location'] ?? ''}'.trim();
    final count = int.tryParse('${store['itemCount'] ?? ''}') ?? 0;
    final distance = rentalDistanceLabel(store);

    return Scaffold(
      backgroundColor: context.gx.bg,
      body: DribbbleBackground(
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 16, 4),
                child: Row(
                  children: [
                    IconButton(
                      icon: Icon(Icons.arrow_back, color: context.gx.ink),
                      onPressed: () => Navigator.pop(context),
                    ),
                    Expanded(
                      child: Text(name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w900,
                              color: context.gx.ink)),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 20, 12),
                child: Text(
                  [
                    if (location.isNotEmpty) location,
                    if (distance != null) distance,
                    if (count > 0) '$count item${count == 1 ? '' : 's'}',
                  ].join(' · '),
                  style: TextStyle(
                      fontSize: 13,
                      color: context.gx.ink.withValues(alpha: 0.5)),
                ),
              ),
              Expanded(
                child: itemsAsync.when(
                  loading: () => GridView.builder(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            mainAxisSpacing: 12,
                            crossAxisSpacing: 12,
                            childAspectRatio: 0.8),
                    itemCount: 6,
                    itemBuilder: (_, __) => const GxSkeleton(
                        width: double.infinity,
                        height: double.infinity,
                        radius: 18),
                  ),
                  error: (e, _) => Center(
                    child: Text('Could not load this store: $e',
                        style: TextStyle(
                            color: context.gx.ink.withValues(alpha: 0.54))),
                  ),
                  data: (catalog) => _StoreCatalog(
                      storeId: storeId, store: store, catalog: catalog),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StoreCatalog extends ConsumerStatefulWidget {
  const _StoreCatalog(
      {required this.storeId, required this.store, required this.catalog});
  final String storeId;
  final Map<String, dynamic> store;
  final RentalCatalog catalog;

  @override
  ConsumerState<_StoreCatalog> createState() => _StoreCatalogState();
}

class _StoreCatalogState extends ConsumerState<_StoreCatalog> {
  String? _category;

  @override
  Widget build(BuildContext context) {
    final listings = widget.catalog.rows.map(RentalListing.new).toList();
    final chips = {for (final item in listings) item.group: item.category};
    final selected = chips.containsKey(_category) ? _category : null;
    final items = selected == null
        ? listings
        : listings.where((item) => item.group == selected).toList();
    final hours = widget.store['openingHours']?.toString().trim() ?? '';
    final description = widget.store['description']?.toString().trim() ?? '';
    final areas =
        (widget.store['serviceAreas'] as List? ?? const []).join(', ');
    final photos = (widget.store['photos'] as List? ?? const [])
        .whereType<String>()
        .where((url) => url.isNotEmpty)
        .toList();
    return RefreshIndicator(
      onRefresh: () async =>
          ref.refresh(rentalCatalogProvider(widget.storeId).future),
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (hours.isNotEmpty ||
              photos.isNotEmpty ||
              description.isNotEmpty ||
              areas.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: Column(
                  spacing: 12,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (description.isNotEmpty) Text(description),
                    if (areas.isNotEmpty) Text('Service areas · $areas'),
                    if (hours.isNotEmpty)
                      Row(children: [
                        Icon(Icons.schedule_outlined,
                            size: 18,
                            color: Theme.of(context).colorScheme.primary),
                        const SizedBox(width: 8),
                        Expanded(
                            child: Text(hours,
                                style: TextStyle(color: context.gx.ink))),
                      ]),
                    if (photos.isNotEmpty) ShopGallery(photos: photos),
                  ],
                ),
              ),
            ),
          if (chips.length > 1)
            SliverToBoxAdapter(
                child: SizedBox(
              height: 56,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: const Text('All'),
                      selected: selected == null,
                      onSelected: (_) => setState(() => _category = null),
                    ),
                  ),
                  for (final c in chips.entries)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(c.value),
                        selected: selected == c.key,
                        onSelected: (_) => setState(() => _category = c.key),
                      ),
                    ),
                ],
              ),
            )),
          if (items.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Text('No items listed yet',
                    style: TextStyle(
                        fontSize: 14,
                        color: context.gx.ink.withValues(alpha: 0.5))),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
              sliver: SliverList.builder(
                itemCount: items.length,
                itemBuilder: (context, i) =>
                    RentalItemCard(items[i], inStore: true),
              ),
            ),
          if (widget.catalog.hasMore)
            SliverToBoxAdapter(
                child: TextButton(
              onPressed: widget.catalog.loading
                  ? null
                  : ref
                      .read(rentalCatalogProvider(widget.storeId).notifier)
                      .loadMore,
              child: Text(widget.catalog.loading
                  ? 'Loading…'
                  : widget.catalog.failed
                      ? 'Could not load items. Try again'
                      : 'Load more items'),
            )),
        ],
      ),
    );
  }
}
