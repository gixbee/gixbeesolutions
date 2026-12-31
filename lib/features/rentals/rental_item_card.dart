import 'package:flutter/material.dart';
import '../../shared/media/profile_photo.dart';
import '../../theme.dart';
import 'rental_images.dart';
import 'rental_market.dart';
import 'rental_store_screen.dart';
import 'rental_templates.dart';
import 'rental_packages.dart';
import 'rental_item_detail_screen.dart';
import 'rental_listing_options.dart';

IconData rentalCategoryIcon(String key) => switch (key) {
      'power_generators' => Icons.bolt,
      'pumps_washers' => Icons.water_drop_outlined,
      'sound_mike_lighting' => Icons.mic_none_rounded,
      'event_furniture_pandal' => Icons.chair_outlined,
      'construction_tools' => Icons.construction_rounded,
      'cooling_utilities' => Icons.ac_unit,
      'tourist_buses' => Icons.directions_bus_outlined,
      'tempo_travellers' || 'force_urbania' => Icons.airport_shuttle_outlined,
      'ev_cars' => Icons.electric_car_outlined,
      _ => vehicleGroups.containsKey(key) || key == 'VEHICLE'
          ? Icons.directions_car_outlined
          : Icons.inventory_2_outlined,
    };

class RentalItemCard extends StatelessWidget {
  const RentalItemCard(this.listing, {super.key, this.inStore = false});
  final bool inStore;
  final RentalListing listing;

  @override
  Widget build(BuildContext context) {
    final item = listing.item;
    final photo = rentalImageUrls(item).firstOrNull;
    final image = photo == null ? null : resolveProfileImageUrl(photo);
    final icon = Icon(rentalCategoryIcon(listing.group),
        size: 30, color: context.gxSuccessInk);
    return Card(
      color: context.gx.card,
      elevation: 0,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: context.gx.border)),
      clipBehavior: Clip.antiAlias,
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (details) => RentalItemDetailScreen(
                  itemId: item['id'].toString(),
                  onViewProvider: inStore
                      ? () => Navigator.pop(details)
                      : () => openRentalProvider(details, item)),
            )),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 64,
              height: 72,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                  color: context.gxSuccessSurface,
                  borderRadius: BorderRadius.circular(14)),
              child: image == null || image.isEmpty
                  ? icon
                  : Image.network(image,
                      fit: BoxFit.cover,
                      cacheWidth: 240,
                      errorBuilder: (_, __, ___) => icon),
            ),
            const SizedBox(width: 12),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text(
                      [
                        listing.category,
                        if (rentalModes.containsKey(listing.mode))
                          rentalModes[listing.mode]!
                      ].join(' · '),
                      style: TextStyle(
                          fontSize: 11,
                          color: context.gxSuccessInk,
                          fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text(listing.name,
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 16)),
                  if (listing.spec.isNotEmpty)
                    Text(listing.spec,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style:
                            TextStyle(color: context.gxMutedInk, fontSize: 12)),
                  const SizedBox(height: 6),
                  Text(
                      inStore
                          ? 'Qty ${item['quantity'] ?? 1} · ${rentalConditionLabel(item['condition'] as String?)}'
                          : listing.providerName,
                      style: const TextStyle(
                          fontWeight: FontWeight.w600, fontSize: 13)),
                  const SizedBox(height: 6),
                  Text(
                      inStore
                          ? listing.package.summary
                          : 'From ${RentalPackages.money(listing.price.$1)} · ${listing.price.$2}',
                      style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 14,
                          color: context.gxSuccessInk)),
                  if (inStore) ...[
                    if (rentalDistanceLabel(item) case final String distance)
                      Text(distance),
                    const SizedBox(height: 8),
                    Text('View & book',
                        style: TextStyle(
                            fontWeight: FontWeight.w800,
                            color: context.gxSuccessInk)),
                  ],
                ])),
            Icon(Icons.chevron_right, size: 20, color: context.gxMutedInk),
          ]),
        ),
      ),
    );
  }
}
