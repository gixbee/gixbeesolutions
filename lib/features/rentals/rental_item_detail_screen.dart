import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../repositories/rentals_repository.dart';
import '../../shared/media/profile_photo.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';
import 'rental_customer_checkout.dart';
import 'rental_customer_quote.dart';
import 'rental_flow_bar.dart';
import 'rental_images.dart';
import 'rental_listing_options.dart';
import 'rental_packages.dart';
import 'rental_schedule.dart';
import 'rental_specifications.dart';
import 'rental_store_screen.dart';

final _detail = FutureProvider.autoDispose.family<RentalRow, String>(
    (ref, id) => ref.watch(rentalsRepositoryProvider).getItemDetail(id));

class RentalItemDetailScreen extends ConsumerWidget {
  const RentalItemDetailScreen(
      {super.key, required this.itemId, this.onViewProvider});

  final String itemId;
  final VoidCallback? onViewProvider;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final details = ref.watch(_detail(itemId));
    final item = details.value;
    return Scaffold(
      backgroundColor: context.gx.bg,
      appBar: AppBar(
          title: Text('${item?['name'] ?? 'Details'}',
              overflow: TextOverflow.ellipsis)),
      body: SafeArea(
        child: details.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => Center(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(apiErrorMessage(error,
                    fallback: 'Could not load this listing.')),
                TextButton(
                    onPressed: () => ref.invalidate(_detail(itemId)),
                    child: const Text('Try again')),
              ]),
            ),
          ),
          data: (row) => RefreshIndicator(
            onRefresh: () => ref.refresh(_detail(itemId).future),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                const RentalFlowBar(step: 3),
                _RentalPhotos(item: row),
                _ListingInfo(item: row, onViewProvider: onViewProvider),
              ],
            ),
          ),
        ),
      ),
      bottomNavigationBar: item == null || details.hasError
          ? null
          : SafeArea(
              minimum: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: GxButton(
                label: item['isAvailable'] == false
                    ? 'Currently unavailable'
                    : 'Check availability & request',
                onTap: item['isAvailable'] == false || details.isLoading
                    ? null
                    : () async {
                        await Navigator.push<void>(
                            context,
                            MaterialPageRoute(
                              builder: (_) =>
                                  RentalCustomerCheckout(item: item),
                            ));
                        if (context.mounted &&
                            ModalRoute.of(context)?.isCurrent == true) {
                          ref.invalidate(_detail(itemId));
                        }
                      },
              ),
            ),
    );
  }
}

class _ListingInfo extends StatelessWidget {
  const _ListingInfo({required this.item, this.onViewProvider});
  final RentalRow item;
  final VoidCallback? onViewProvider;

  Future<void> _contact(BuildContext context, Uri uri) async {
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    if (context.mounted) {
      showGxSnack(context, 'Could not open vendor contact',
          type: GxSnackType.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final package = RentalPackages.fromItem(item);
    final terms = package.terms;
    final selfDrive = terms['rentalMode'] == 'self_drive';
    final specs = rentalSpecifications(item['specifications']);
    final provider = item['vendorName'] ?? 'this provider';
    final digits =
        '${item['vendorPhone'] ?? ''}'.replaceAll(RegExp(r'[^0-9]'), '');
    final phone = digits.length == 10 ? '91$digits' : digits;
    final bookings = rentalRows(item['bookedRanges']);
    final related = rentalRows(item['moreFromVendor']);
    final title = Theme.of(context).textTheme.titleMedium;
    final details = [
      if (terms['variant'] != null) terms['variant'],
      if (package.isVehicle) ...[
        if (terms['seats'] != null) '${terms['seats']} passenger seats',
        if (terms['ac'] != null) terms['ac'] == true ? 'AC' : 'Non-AC',
      ] else if (item['category'] != null)
        rentalCategoryLabel(item['category']),
      if (item['condition'] != null) rentalConditionLabel(item['condition']),
      'Minimum ${item['minHoursToRent'] ?? 1} h',
    ];
    num amount(String key) => num.tryParse('${item[key]}') ?? 0;

    Widget panel(List<Widget> children) => Card(
          margin: const EdgeInsets.only(top: 12),
          elevation: 0,
          color: context.gx.card,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(color: context.gx.border)),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: children),
          ),
        );

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      panel([
        if (package.isVehicle)
          Text(selfDrive ? 'Self-drive' : 'With driver',
              style: TextStyle(
                  color: context.gxInfoInk, fontWeight: FontWeight.w700)),
        Text(package.summary,
            style: TextStyle(
                color: context.gxAccentInk,
                fontSize: 18,
                fontWeight: FontWeight.w800)),
        Text(details.join(' · ')),
        if ('${item['description'] ?? ''}'.trim().isNotEmpty)
          Text(item['description']),
        for (final spec in specs)
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
                child: Text(spec.label,
                    style: TextStyle(color: context.gxMutedInk))),
            Expanded(child: Text(spec.value, textAlign: TextAlign.end)),
          ]),
      ]),
      panel([
        Text('What you should know', style: title),
        if (package.rates.isEmpty)
          Text(item['dailyRate'] != null
              ? 'Hourly pricing applies under 24 hours. Longer rentals are billed in full 24-hour blocks.'
              : 'Hourly pricing is prorated.'),
        if (package.billing.isNotEmpty) Text(package.billing),
        if (package.isVehicle && !selfDrive)
          const Text('The estimate includes the driver and any driver batta.'),
        if (selfDrive) const Text('A valid driving licence is required.'),
        if (amount('depositPerUnit') > 0)
          Text(
              'Refundable deposit of ${RentalPackages.money(amount('depositPerUnit'))} per unit, included in the total.'),
        if (amount('advanceAmount') > 0)
          Text(
              'Booking advance of ${RentalPackages.money(amount('advanceAmount'))} per unit if required.')
        else
          Text(
              'Booking advance of ${amount('advancePercent') > 0 ? amount('advancePercent') : 20}% if required.'),
        if (amount('lateFeePerHour') > 0)
          Text(
              'Late fee of ${RentalPackages.money(amount('lateFeePerHour'))} per extra hour.'),
        Text(rentalCancelPolicyCopy(item['cancellationPolicy']).$2),
        const Divider(),
        Text('Pickup & availability', style: title),
        Text(
            '${item['pickupAddress'] ?? 'Coordinate pickup with the provider'}'),
        if ('${item['pickupInstructions'] ?? ''}'.trim().isNotEmpty)
          Text(item['pickupInstructions']),
        if (item['deliveryAvailable'] == true)
          Text(
              'Delivery available · ${RentalPackages.money(amount('deliveryFee'))} per request'),
        Text('${rentalOpeningHours(item)} IST'),
        if (bookings.isNotEmpty)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Booked and blocked times'),
            children: [
              for (final slot in bookings)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                      '${rentalDateTime(slot['start'])} – ${rentalDateTime(slot['end'])} IST · ${slot['quantity'] ?? 1} units'),
                ),
            ],
          ),
      ]),
      if (item['businessId'] != null || onViewProvider != null)
        TextButton.icon(
          style: TextButton.styleFrom(alignment: Alignment.centerLeft),
          onPressed: onViewProvider ?? () => openRentalProvider(context, item),
          icon: const Icon(Icons.storefront_outlined),
          label: Text('View all from $provider'),
        ),
      if (phone.length >= 10 && phone.length <= 15)
        Wrap(spacing: 10, children: [
          OutlinedButton.icon(
              onPressed: () =>
                  _contact(context, Uri(scheme: 'tel', path: '+$phone')),
              icon: const Icon(Icons.call_outlined),
              label: const Text('Call vendor')),
          OutlinedButton.icon(
              onPressed: () => _contact(context, Uri.https('wa.me', '/$phone')),
              icon: const Icon(Icons.chat_bubble_outline),
              label: const Text('WhatsApp')),
        ]),
      if (related.isNotEmpty)
        panel([
          Text('More from this provider', style: title),
          for (final row in related)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(row['name']),
              subtitle: Text(RentalPackages.fromItem(row).summary),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push<void>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => RentalItemDetailScreen(itemId: row['id']),
                  )),
            ),
        ]),
      const SizedBox(height: 16),
    ]);
  }
}

class _RentalPhotos extends StatefulWidget {
  const _RentalPhotos({required this.item});
  final RentalRow item;
  @override
  State<_RentalPhotos> createState() => _RentalPhotosState();
}

class _RentalPhotosState extends State<_RentalPhotos> {
  int page = 0;
  @override
  Widget build(BuildContext context) {
    final photos = rentalImageUrls(widget.item);
    final fallback = Container(
      alignment: Alignment.bottomLeft,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
          gradient: LinearGradient(
              colors: context.gxActionGradient,
              begin: Alignment.topLeft,
              end: Alignment.bottomRight)),
      child: Text(widget.item['name'],
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
              color: context.gx.onAccent,
              fontSize: 20,
              fontWeight: FontWeight.w900)),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: SizedBox(
        height: 170,
        child: photos.isEmpty
            ? fallback
            : Stack(fit: StackFit.expand, children: [
                PageView.builder(
                  itemCount: photos.length,
                  onPageChanged: (index) => setState(() => page = index),
                  itemBuilder: (_, index) => Image.network(
                    resolveProfileImageUrl(photos[index]) ?? photos[index],
                    fit: BoxFit.cover,
                    cacheWidth: 800,
                    errorBuilder: (_, __, ___) => fallback,
                  ),
                ),
                if (photos.length > 1)
                  Positioned(
                      right: 8,
                      bottom: 8,
                      child:
                          Chip(label: Text('${page + 1} / ${photos.length}'))),
              ]),
      ),
    );
  }
}
