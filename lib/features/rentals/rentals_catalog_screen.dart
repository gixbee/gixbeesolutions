import '../../shared/widgets/module_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../repositories/rentals_repository.dart';
import '../../repositories/cities_repository.dart';
import '../../repositories/worker_repository.dart';
import '../../shared/widgets/gx_pressable.dart';
import '../../shared/widgets/gx_skeleton.dart';
import '../../theme.dart';
import 'my_rentals_screen.dart';
import 'owner_rentals_screen.dart';
import 'rental_images.dart';
import 'rental_store_screen.dart';
import 'rental_browse_screen.dart';
import 'rental_flow_bar.dart';
import 'rental_market.dart';

/// Both home shortcuts enter the same stack, including the return from checkout.
class RentalsCatalogScreen extends ConsumerStatefulWidget {
  const RentalsCatalogScreen({super.key});

  static void open(BuildContext context) => Navigator.push(
      context,
      MaterialPageRoute(
        settings: const RouteSettings(name: '/rentals'),
        builder: (_) => const RentalsCatalogScreen(),
      ));

  @override
  ConsumerState<RentalsCatalogScreen> createState() =>
      _RentalsCatalogScreenState();
}

class _RentalsCatalogScreenState extends ConsumerState<RentalsCatalogScreen> {
  RentalDistrict? _chosen;

  @override
  Widget build(BuildContext context) {
    final districts = ref.watch(rentalDistrictsProvider);
    final city = ref.watch(currentCityProvider);
    final address = ref.watch(selectedLocationProvider)?.address ?? '';
    final location =
        address.split(',').map((s) => s.trim().toLowerCase()).toSet();
    final areas = districts.value ?? const <RentalDistrict>[];
    final district = _chosen ??
        areas
            .where((d) =>
                d.state.toLowerCase() == city?.state.toLowerCase() &&
                d.name.toLowerCase() == city?.name.toLowerCase())
            .firstOrNull ??
        areas
            .where((d) =>
                location.contains(d.name.toLowerCase()) &&
                location.contains(d.state.toLowerCase()))
            .firstOrNull ??
        (city == null && address.isEmpty
            ? areas.where((d) => d.name == 'Pathanamthitta').firstOrNull
            : null);
    return Scaffold(
      backgroundColor: context.gx.bg,
      appBar: AppBar(
        title: const Text('Rentals'),
        actions: [
          TextButton.icon(
            onPressed: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const MyRentalsScreen())),
            icon: const Icon(Icons.receipt_long_outlined, size: 19),
            label: const Text('My requests'),
          ),
          IconButton(
            tooltip: 'Rent out my items',
            onPressed: () => Navigator.push(
                context,
                ModuleRoute.business(
                    builder: (_) => const OwnerRentalsScreen())),
            icon: const Icon(Icons.storefront_outlined),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () async => district == null
              ? ref.refresh(rentalDistrictsProvider.future)
              : ref.refresh(districtRentalsProvider(district.id).future),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              const RentalFlowBar(step: 0),
              const SizedBox(height: 22),
              Text('Book equipment & vehicles',
                  style: TextStyle(
                      fontSize: 24,
                      height: 1.1,
                      letterSpacing: -.7,
                      fontWeight: FontWeight.w900,
                      color: context.gx.ink)),
              const SizedBox(height: 6),
              Text('Verified local rental providers',
                  style: TextStyle(color: context.gxMutedInk)),
              const SizedBox(height: 24),
              districts.when(
                loading: () =>
                    const GxSkeleton(width: double.infinity, height: 60),
                error: (_, __) => _retry('Could not load districts',
                    () => ref.invalidate(rentalDistrictsProvider)),
                data: (rows) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      InkWell(
                        onTap: rows.isEmpty
                            ? null
                            : () async {
                                final result = await _pickDistrict(
                                    context, rows, district);
                                if (result != null && mounted) {
                                  setState(() => _chosen = result);
                                }
                              },
                        child: InputDecorator(
                          decoration: InputDecoration(
                            filled: true,
                            fillColor: context.gx.card,
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14)),
                            labelText: 'Deliver to district',
                            prefixIcon: Icon(Icons.location_on_outlined,
                                color: context.gxSuccessInk),
                            suffixIcon: const Icon(Icons.expand_more),
                          ),
                          child: Text(
                              rows.isEmpty
                                  ? 'No districts available'
                                  : district == null
                                      ? 'Choose a district'
                                      : '${district.name}, ${district.state}',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text('Listings update when you change district.',
                          style: TextStyle(
                              fontSize: 12, color: context.gxMutedInk)),
                      if (district != null) ...[
                        const SizedBox(height: 24),
                        const Text('I need',
                            style: TextStyle(
                                fontSize: 18, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 10),
                        ref.watch(districtRentalsProvider(district.id)).when(
                              loading: () => const GxSkeleton(
                                  width: double.infinity, height: 110),
                              error: (_, __) => _retry(
                                  'Could not load listings',
                                  () => ref.invalidate(
                                      districtRentalsProvider(district.id))),
                              data: (items) => Column(children: [
                                if (items.isEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 14),
                                    child: Text(
                                        'No rentals in ${district.name} yet. Choose another district or check nearby stores.'),
                                  ),
                                for (final track in RentalTrack.values)
                                  _track(
                                      context,
                                      district,
                                      track,
                                      items
                                          .where((i) => i.track == track)
                                          .length),
                              ]),
                            ),
                      ],
                    ]),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => Navigator.push(context,
                    MaterialPageRoute(builder: (_) => const _NearbyStores())),
                icon: const Icon(Icons.near_me_outlined, size: 18),
                label: const Text('Nearby rental stores'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _retry(String message, VoidCallback retry) => Column(children: [
        Text(message),
        TextButton.icon(
            onPressed: retry,
            icon: const Icon(Icons.refresh),
            label: const Text('Try again')),
      ]);

  Widget _track(BuildContext context, RentalDistrict district,
      RentalTrack track, int count) {
    final vehicle = track == RentalTrack.vehicle;
    return RentalChoiceCard(
      icon: vehicle
          ? Icons.directions_car_outlined
          : Icons.precision_manufacturing_outlined,
      title: track.title,
      description: vehicle
          ? 'Self drive or with driver, from hatchbacks to travellers and coaches'
          : 'Generators, pumps, sound, lighting, furniture, tools and coolers',
      count: count,
      emptyLabel: 'Not in this district',
      onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                RentalBrowseScreen(district: district, track: track),
          )),
    );
  }
}

Future<RentalDistrict?> _pickDistrict(
    BuildContext context, List<RentalDistrict> rows, RentalDistrict? current) {
  var query = '';
  final sorted = [...rows]..sort((a, b) {
      final priority = current?.state ?? 'Kerala';
      if ((a.state == priority) != (b.state == priority)) {
        return a.state == priority ? -1 : 1;
      }
      return a.state == b.state
          ? a.name.compareTo(b.name)
          : a.state.compareTo(b.state);
    });
  return showModalBottomSheet<RentalDistrict>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => Padding(
      padding: EdgeInsets.fromLTRB(
          16, 0, 16, MediaQuery.viewInsetsOf(context).bottom),
      child: FractionallySizedBox(
          heightFactor: .8,
          child: StatefulBuilder(builder: (context, update) {
            final matches = sorted
                .where(
                    (d) => '${d.name} ${d.state}'.toLowerCase().contains(query))
                .toList();
            return Column(children: [
              TextField(
                decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Search district or state'),
                onChanged: (v) => update(() => query = v.toLowerCase().trim()),
              ),
              if (matches.isEmpty)
                const Padding(
                    padding: EdgeInsets.all(20),
                    child: Text('No matching districts')),
              Expanded(
                  child: ListView.builder(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                itemCount: matches.length,
                itemBuilder: (context, i) {
                  final d = matches[i];
                  return ListTile(
                    title: Text(d.name),
                    subtitle: Text(d.state),
                    trailing: d == current
                        ? Icon(Icons.check_circle, color: context.gxSuccessInk)
                        : null,
                    onTap: () => Navigator.pop(context, d),
                  );
                },
              )),
            ]);
          })),
    ),
  );
}

/// Nearby verified rental stores (city or GPS radius), then items inside a store.
class _NearbyStores extends ConsumerWidget {
  const _NearbyStores();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final storesAsync = ref.watch(rentalCatalogProvider(null));
    final hasFix = ref.watch(selectedLocationProvider) != null ||
        ref.watch(currentCityProvider) != null;

    return Scaffold(
      backgroundColor: context.gx.bg,
      appBar: AppBar(title: const Text('Nearby rental stores')),
      body: SafeArea(
        child: storesAsync.when(
          loading: () => ListView.builder(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            itemCount: 6,
            itemBuilder: (_, __) => const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: GxSkeleton(width: double.infinity, height: 88, radius: 18),
            ),
          ),
          error: (e, _) => Center(
            child: Text('Could not load rental stores: $e',
                style:
                    TextStyle(color: context.gx.ink.withValues(alpha: 0.54))),
          ),
          data: (catalog) => catalog.rows.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.storefront_outlined,
                          size: 44,
                          color: context.gx.ink.withValues(alpha: 0.25)),
                      const SizedBox(height: 12),
                      Text(
                          hasFix
                              ? 'No rental stores near you yet'
                              : 'Turn on location to see stores near you',
                          style: TextStyle(
                              fontSize: 14,
                              color: context.gx.ink.withValues(alpha: 0.5))),
                      const SizedBox(height: 4),
                      Text(
                          hasFix
                              ? 'Stores in your city or within 25 km will show here'
                              : 'Rentals are shown around your current city',
                          style: TextStyle(
                              fontSize: 12,
                              color: context.gx.ink.withValues(alpha: 0.35))),
                    ],
                  ),
                )
              : RefreshIndicator(
                  onRefresh: () async =>
                      ref.refresh(rentalCatalogProvider(null).future),
                  child: ListView.separated(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                    itemCount: catalog.rows.length + (catalog.hasMore ? 1 : 0),
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (context, i) {
                      if (i < catalog.rows.length) {
                        return _storeCard(context, catalog.rows[i]);
                      }
                      return TextButton(
                        onPressed: catalog.loading
                            ? null
                            : ref
                                .read(rentalCatalogProvider(null).notifier)
                                .loadMore,
                        child: Text(catalog.loading
                            ? 'Loading…'
                            : catalog.failed
                                ? 'Could not load stores. Try again'
                                : 'Load more stores'),
                      );
                    },
                  ),
                ),
        ),
      ),
    );
  }

  Widget _storeCard(BuildContext context, Map<String, dynamic> store) {
    final count = int.tryParse('${store['itemCount'] ?? 0}') ?? 0;
    final location = '${store['location'] ?? ''}'.trim();
    final distance = rentalDistanceLabel(store);
    return GxPressable(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => RentalStoreScreen(store: store)),
      ),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: context.gx.card,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: context.gx.border, width: 1.5),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: context.gx.card2,
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Icon(Icons.storefront_rounded,
                  color: GixbeeTheme.accentTeal, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${store['name'] ?? 'Rental store'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: context.gx.ink)),
                  const SizedBox(height: 3),
                  Text(
                    [
                      if (location.isNotEmpty) location,
                      if (distance != null) distance,
                      '$count item${count == 1 ? '' : 's'}',
                    ].join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 12,
                        color: context.gx.ink.withValues(alpha: 0.5)),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded,
                color: context.gx.ink.withValues(alpha: 0.35)),
          ],
        ),
      ),
    );
  }
}
