import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/hall_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../events/hall_customer_flow_screen.dart';
import '../events/hall_customer_model.dart';
import '../events/hall_customer_ui.dart';
import 'hall_access.dart';

// Read the owner's saved details even if the listing is currently paused.
// No customer search, calendar checks or booking actions are needed.
final _previewData = FutureProvider.autoDispose
    .family<Map<String, dynamic>, (String, String)>((ref, key) async {
  final repo = ref.watch(hallRepositoryProvider);
  final (venue, media) = await (
    repo.getVenue(key.$1),
    repo.listMedia(key.$1, key.$2),
  ).wait;
  // The public gallery shows the 24 most recent photos.
  media.sort((a, b) => (b['createdAt'] as String? ?? '')
      .compareTo(a['createdAt'] as String? ?? ''));
  return {
    'parking': venue['commonParking'],
    'plannedHallCount': venue['plannedHallCount'],
    'photos': media.take(24).map((m) => m['url']).toList(),
  };
});

class HallListingPreview extends HallAccessScreen {
  const HallListingPreview(
      {super.key, required super.business, required this.hall});

  final Map<String, dynamic> hall;

  @override
  Widget buildVerified(Business current) {
    final package = hall['package'] as Map? ?? const {};
    final saved = hall['packageSaved'] == true;
    final paused = hall['listingActive'] != true;
    return HallPage(
      title: 'Listing preview',
      body: Consumer(builder: (context, ref, _) {
        final provider = _previewData((current.id, hall['id'] as String));
        return ref.watch(provider).when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => GxNetworkError(
                title: 'Preview unavailable',
                error: error,
                onRetry: () => ref.invalidate(provider),
              ),
              data: (details) => HallListingOverview.preview(
                hall: {
                  ...details,
                  'hallName': hall['name'],
                  'spaceType': hall['spaceType'],
                  'coverImageUrl': hall['coverImageUrl'],
                  'package': package,
                  'businessName': current.name,
                  'location': current.address,
                },
                previewBanner: HallPanel(
                  color: hallTint,
                  padding: const EdgeInsets.all(12),
                  child: Row(spacing: 10, children: [
                    const Icon(Icons.visibility_outlined, color: hallGreen),
                    Expanded(
                        child: Text(!saved
                            ? 'Preview only · Finish setup to publish this hall.'
                            : paused
                                ? 'Preview only · This listing is paused.'
                                : 'Preview only · Customers choose a date to check availability.')),
                  ]),
                ),
                additionalSections: [
                  if (package.isNotEmpty) _prices(package),
                ],
              ),
            );
      }),
    );
  }

  Widget _prices(Map package) {
    final offers =
        (package['slotOffers'] as List? ?? const []).whereType<Map>();
    final rows = <Widget>[];
    for (final slot in offers) {
      final withoutAc = HallCustomerModel.offer(slot, false);
      final withAc = hall['spaceType'] == 'outdoor'
          ? null
          : HallCustomerModel.offer(slot, true);
      if (withoutAc == null && withAc == null) continue;
      final hours =
          [slot['hallFrom'], slot['hallTo']].whereType<String>().join(' – ');
      rows.addAll([
        if (rows.isNotEmpty) const Divider(),
        Text(
            [slot['label'], hours]
                .whereType<String>()
                .where((s) => s.isNotEmpty)
                .join(' · '),
            style: const TextStyle(fontWeight: FontWeight.w700)),
        if (withoutAc != null) HallFact('Without AC', hallMoney(withoutAc)),
        if (withAc != null) HallFact('With AC', hallMoney(withAc)),
      ]);
    }
    return HallPanel(
        child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        const Text('Time slots & prices',
            style: TextStyle(
                color: hallInk, fontSize: 16, fontWeight: FontWeight.w700)),
        if (rows.isEmpty) const Text('No time slots configured.') else ...rows,
      ],
    ));
  }
}
