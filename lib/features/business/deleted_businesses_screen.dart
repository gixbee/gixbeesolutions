import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../repositories/business_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../../shared/widgets/gx_sheet.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../home/offer_categories.dart';
import 'business_thumbnail.dart';

final deletedBusinessesProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>(
        (ref) => ref.watch(businessRepositoryProvider).deletedBusinesses());

class DeletedBusinessesScreen extends ConsumerStatefulWidget {
  const DeletedBusinessesScreen(
      {super.key, this.shopOnly = false, this.currentShop, this.currentRental});
  final bool shopOnly;
  final Business? currentShop;
  final Business? currentRental;
  @override
  ConsumerState<DeletedBusinessesScreen> createState() =>
      _DeletedBusinessesScreenState();
}

class _DeletedBusinessesScreenState
    extends ConsumerState<DeletedBusinessesScreen> {
  bool _busy = false;

  Future<void> _restore(Map<String, dynamic> row) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(businessRepositoryProvider).restoreBusiness(row['id']);
      if (!mounted) return;
      ref.invalidate(deletedBusinessesProvider);
      invalidateBusinessAccess(ref);
      showGxSnack(context, '${row["name"]} restored');
    } catch (e) {
      if (mounted) {
        showGxSnack(
            context,
            apiErrorMessage(e,
                fallback: 'Could not restore the business. Please try again.'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _row(Map<String, dynamic> row) {
    final deleted = DateTime.tryParse(row['deletedAt'] ?? '')?.toLocal();
    final days = row['remainingDays'];
    final kept = row['kept'];
    final shop = row['type'] == 'SHOP' ? Business.fromJson(row) : null;
    final category = shop?.shopCategory ?? shop?.specialty;
    return Card(
        child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(spacing: 10, children: [
                    if (shop != null)
                      BusinessThumbnail(
                        coverImageUrl: shop.coverImageUrl,
                        shopCategory: category,
                        size: 44,
                      ),
                    Expanded(
                      child: Text(row['name'],
                          style: Theme.of(context).textTheme.titleMedium),
                    ),
                  ]),
                  if (deleted != null)
                    Text('Deleted ${DateFormat.yMMMd().format(deleted)}'),
                  Text('$days ${days == 1 ? "day" : "days"} left to restore'),
                  if (kept is Map)
                    Text(
                        '${kept["offers"]} offers · ${kept["coupons"]} coupon records · ${kept["refunds"]} refunds kept'),
                  const SizedBox(height: 10),
                  OverflowBar(
                    spacing: 8,
                    overflowSpacing: 8,
                    children: [
                      FilledButton.icon(
                          onPressed:
                              _busy || days == 0 ? null : () => _restore(row),
                          icon: const Icon(Icons.restore),
                          label: Text(
                              shop != null ? 'Restore Business' : 'Restore')),
                      if (shop != null && kept is Map)
                        OutlinedButton(
                          onPressed: () => _history(shop, deleted, kept),
                          child: const Text('View history'),
                        ),
                    ],
                  ),
                ])));
  }

  void _history(Business shop, DateTime? deleted, Map kept) {
    final category = shop.shopCategory ?? shop.specialty;
    showGxSheet<void>(
      context,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            Text('Business history',
                style: Theme.of(context).textTheme.titleLarge),
            Text(shop.name, style: Theme.of(context).textTheme.titleMedium),
            if (category != null) Text(shopCategoryLabel(category)),
            if (shop.address?.isNotEmpty == true) Text(shop.address!),
            if (shop.createdAt != null)
              Text(
                  'Registered ${DateFormat.yMMMd().format(shop.createdAt!.toLocal())}'),
            if (deleted != null)
              Text('Deleted ${DateFormat.yMMMd().add_jm().format(deleted)}'),
            const Divider(),
            Text('Offers kept · ${kept["offers"]}'),
            Text('Coupon records kept · ${kept["coupons"]}'),
            Text('Refunds kept · ${kept["refunds"]}'),
            OutlinedButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => BusinessWorkspace(
      builder: (context) => Scaffold(
          appBar: AppBar(title: const Text('Deleted businesses')),
          body: SafeArea(
              child: ref.watch(deletedBusinessesProvider).when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (e, _) => GxNetworkError(
                      error: e,
                      onRetry: () => ref.invalidate(deletedBusinessesProvider)),
                  data: (all) {
                    final current = widget.currentRental ?? widget.currentShop;
                    final rows = all.where((row) => widget.currentRental != null
                        ? row['type'] == 'RENTAL'
                        : !widget.shopOnly || row['type'] == 'SHOP');
                    return Align(
                        alignment: Alignment.topCenter,
                        child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 700),
                            child: ListView(
                                padding: const EdgeInsets.all(16),
                                children: [
                                  if (_busy) const LinearProgressIndicator(),
                                  if (rows.isEmpty)
                                    Text('No deleted businesses',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleLarge),
                                  Text(widget.currentRental != null
                                      ? 'Your rental items are hidden. Items and booking history are kept. You can restore a business within 30 days.'
                                      : widget.shopOnly
                                          ? 'Deleted shops are hidden from customer search. Photos, offers, coupon history and refund records are kept. You can restore a shop within 30 days.'
                                          : 'Deleted listings are hidden from customers. You can restore deleted Shop, Rental and Makeup & Beauty listings within 30 days.'),
                                  const SizedBox(height: 12),
                                  for (final row in rows) _row(row),
                                  if (!_busy && current?.status == 'VERIFIED')
                                    DeleteShopButton(business: current!),
                                ])));
                  }))));
}

/// Both entry points return true after deletion, so the dashboard can close.
class DeleteShopButton extends ConsumerStatefulWidget {
  const DeleteShopButton({super.key, required this.business});
  final Business business;

  @override
  ConsumerState<DeleteShopButton> createState() => _DeleteShopButtonState();
}

class _DeleteShopButtonState extends ConsumerState<DeleteShopButton> {
  bool _busy = false;

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
              title: const Text('Delete business?'),
              content: Text(
                  '${widget.business.name} will be hidden from customer search. '
                  'You can restore it within 30 days. Existing records are kept.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(dialog, false),
                    child: const Text('Cancel')),
                FilledButton(
                    style: FilledButton.styleFrom(
                        backgroundColor: Theme.of(dialog).colorScheme.error),
                    onPressed: () => Navigator.pop(dialog, true),
                    child: const Text('Delete')),
              ],
            ));
    if (!mounted || confirmed != true || _busy) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(businessRepositoryProvider)
          .archiveBusiness(widget.business.id);
      if (!mounted) return;
      ref.invalidate(deletedBusinessesProvider);
      invalidateBusinessAccess(ref);
      showGxSnack(
          context,
          widget.business.type == 'RENTAL'
              ? 'Rental business deleted. You can restore it within 30 days.'
              : 'Shop deleted. You can restore it within 30 days.');
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      showGxSnack(context, apiErrorMessage(error), type: GxSnackType.error);
    }
  }

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
        onPressed: _busy ? null : _delete,
        style: OutlinedButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.error),
        icon: const Icon(Icons.delete_outline),
        label: Text(_busy ? 'Deleting…' : 'Delete Business'),
      );
}
