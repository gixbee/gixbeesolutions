part of 'todays_offers_screen.dart';

bool _matches(NearbyShop shop, String query) =>
    '${shopCategoryLabel(shop.category)} ${shop.category} ${shop.name} ${shop.location}'
        .toLowerCase()
        .contains(query);

class _TileIcon extends StatelessWidget {
  const _TileIcon({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        width: 46,
        height: 46,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: context.gxAccentInk.withValues(alpha: .09),
          borderRadius: BorderRadius.circular(13),
        ),
        child: child,
      );
}

class _CategoryCard extends StatelessWidget {
  const _CategoryCard(
      {required this.category, required this.shops, required this.onTap});
  final String category;
  final List<NearbyShop> shops;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final walk = shops.fold(0, (n, shop) => n + shop.walkIns.length);
    final left = shops.fold(0, (n, shop) => n + shop.available);
    final sold = left == 0 && shops.any((s) => s.liveBatches.isNotEmpty);
    return _OfferTile(
      onTap: onTap,
      children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          _TileIcon(
              child: ShopCategoryIcon(
                  category: category, color: context.gxAccentInk)),
          Icon(Icons.chevron_right_rounded, color: context.gxMutedInk),
        ]),
        const SizedBox(height: 9),
        Text(shopCategoryLabel(category),
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
        const SizedBox(height: 4),
        Text('$walk walk-in offer${walk == 1 ? "" : "s"}',
            style: TextStyle(color: context.gxMutedInk, fontSize: 12)),
        const SizedBox(height: 8),
        Text(
            left > 0
                ? '$left coupon${left == 1 ? "" : "s"} left'
                : sold
                    ? 'Coupons sold out'
                    : 'No coupon today',
            style: TextStyle(
                color: sold ? context.gxWarningInk : context.gxAccentInk,
                fontSize: 12,
                fontWeight: FontWeight.w800)),
      ],
    );
  }
}

class _OfferTile extends StatelessWidget {
  const _OfferTile({required this.onTap, required this.children});
  final VoidCallback onTap;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Material(
        color: context.gx.card,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(15),
          side: BorderSide(color: context.gx.border),
        ),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children),
          ),
        ),
      );
}

enum _Filter {
  all('All'),
  walk('Walk-in offers'),
  coupons('Coupons');

  const _Filter(this.label);
  final String label;
}

class _ShopBrowser extends ConsumerStatefulWidget {
  const _ShopBrowser(
      {this.category, this.query = '', this.showDistrictPicker = false});
  final String? category;
  final String query;
  final bool showDistrictPicker;

  @override
  ConsumerState<_ShopBrowser> createState() => _ShopBrowserState();
}

class _ShopBrowserState extends ConsumerState<_ShopBrowser> {
  _Filter filter = _Filter.all;

  @override
  Widget build(BuildContext context) {
    final category = widget.category;
    final discovery = ref.watch(shopDiscoveryProvider);
    return Scaffold(
      backgroundColor: context.gx.bg,
      appBar: AppBar(
          title: Text(category == null
              ? 'All businesses'
              : shopCategoryLabel(category))),
      body: SafeArea(
        child: discovery.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, __) => const Center(child: _DiscoveryError()),
          data: (data) {
            final district = data.district;
            final shops = data.shops
                .where((shop) =>
                    (category == null || shop.category == category) &&
                    _matches(shop, widget.query) &&
                    switch (filter) {
                      _Filter.all => true,
                      _Filter.walk => shop.walkIns.isNotEmpty,
                      _Filter.coupons => shop.available > 0,
                    })
                .toList();
            return RefreshIndicator(
              onRefresh: () => reloadShopCustomer(ref),
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
                physics: const AlwaysScrollableScrollPhysics(),
                itemCount: shops.length + 2,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (widget.showDistrictPicker || district == null)
                            _OfferLocation(data: data)
                          else
                            Row(children: [
                              Icon(Icons.place_outlined,
                                  size: 18, color: context.gxAccentInk),
                              const SizedBox(width: 6),
                              Expanded(
                                  child: Text([
                                district['name'],
                                district['stateName']
                              ].whereType<String>().join(', '))),
                            ]),
                          const SizedBox(height: 12),
                          Wrap(spacing: 6, children: [
                            for (final item in _Filter.values)
                              ChoiceChip(
                                label: Text(item.label),
                                showCheckmark: false,
                                selected: filter == item,
                                selectedColor: GixbeeTheme.greenAction,
                                labelStyle: TextStyle(
                                    color: filter == item
                                        ? context.gx.onAccent
                                        : context.gx.ink,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700),
                                onSelected: (_) =>
                                    setState(() => filter = item),
                              ),
                          ]),
                          const SizedBox(height: 12),
                          Text(
                              '${shops.length} business${shops.length == 1 ? "" : "es"}',
                              style: TextStyle(
                                  fontSize: 13, color: context.gxMutedInk)),
                          const SizedBox(height: 10),
                          if (shops.isEmpty)
                            const Text(
                                'No matching businesses. Try another filter or district.'),
                        ]);
                  }
                  if (index > shops.length) {
                    return filter == _Filter.all
                        ? _PartnerOffers(
                            category: category, query: widget.query)
                        : const SizedBox.shrink();
                  }
                  final shop = shops[index - 1];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _BusinessCard(
                        shop: shop, coupons: filter == _Filter.coupons),
                  );
                },
              ),
            );
          },
        ),
      ),
    );
  }
}

class _BusinessCard extends StatelessWidget {
  const _BusinessCard({required this.shop, required this.coupons});
  final NearbyShop shop;
  final bool coupons;

  @override
  Widget build(BuildContext context) {
    final batch = shop.featuredBatch ?? shop.liveBatches.firstOrNull;
    final sold = shop.available == 0;
    final ink = sold ? context.gxWarningInk : context.gxAccentInk;
    return _OfferTile(
      onTap: () => _open(
          context, ShopOffersDetail(businessId: shop.id, showCoupons: coupons)),
      children: [
        Row(children: [
          _TileIcon(
              child: ShopCategoryIcon(
                  category: shop.category, color: context.gxAccentInk)),
          const SizedBox(width: 12),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(shopCategoryLabel(shop.category),
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: context.gxAccentInk)),
                const SizedBox(height: 3),
                Text(shop.name,
                    style: const TextStyle(
                        fontWeight: FontWeight.w800, fontSize: 17)),
                if (shop.location.isNotEmpty)
                  Text(shop.location,
                      style:
                          TextStyle(color: context.gxMutedInk, fontSize: 13)),
              ])),
          Icon(Icons.chevron_right_rounded, color: context.gxAccentInk),
        ]),
        const Divider(height: 24),
        Row(children: [
          _count(context, '${shop.walkIns.length}', 'Walk-in offers'),
          _count(
              context,
              shop.total > 0 ? '${shop.available}/${shop.total}' : '0',
              'Coupons left'),
        ]),
        if (batch != null) ...[
          const SizedBox(height: 10),
          Container(
            decoration: BoxDecoration(
                color: ink.withValues(alpha: .08),
                borderRadius: BorderRadius.circular(11)),
            padding: const EdgeInsets.all(10),
            child: Row(children: [
              Icon(Icons.confirmation_number_outlined, size: 18, color: ink),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(
                      sold ? "Sold out · ${batch['title']}" : shop.teaser,
                      style: TextStyle(
                          color: ink,
                          fontSize: 13,
                          fontWeight: FontWeight.w700))),
            ]),
          ),
        ],
      ],
    );
  }

  Widget _count(BuildContext context, String amount, String label) => Expanded(
          child: Column(children: [
        Text(amount,
            style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: context.gxAccentInk)),
        Text(label,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: context.gxMutedInk)),
      ]));
}
