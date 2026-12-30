import 'package:flutter/material.dart';
import 'rental_decision.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../repositories/rentals_repository.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';
import 'rental_packages.dart';
import 'rental_schedule.dart';
import '../../shared/widgets/business_workspace.dart';
import 'rental_fulfillment_card.dart';

class RentalRequests extends StatefulWidget {
  const RentalRequests(
      {super.key,
      required this.rows,
      required this.items,
      required this.businessId,
      this.initialItemId,
      this.initialRequestId,
      this.initialStage = 'All',
      required this.onChanged});
  final List<RentalRow> rows, items;
  final String? businessId, initialItemId, initialRequestId;
  final String initialStage;
  final Future<void> Function() onChanged;
  @override
  State<RentalRequests> createState() => _RentalRequestsState();
}

class _RentalRequestsState extends State<RentalRequests> {
  late String? _item = widget.initialItemId;
  late String _status = widget.initialStage;
  String _query = '';
  @override
  Widget build(BuildContext context) {
    final rows = widget.rows.where((row) {
      if (_item != null && row['itemId'] != _item) return false;
      if (_status != 'All' && rentalStage(row) != _status) return false;
      return _query.isEmpty ||
          [
            row['code'],
            row['clientName'],
            row['renter']?['name'],
            row['phoneLast4'],
            row['renter']?['phoneLast4'],
            row['name'],
            row['item']?['name']
          ].any(
              (v) => v != null && v.toString().toLowerCase().contains(_query));
    }).toList();
    final index = rows.indexWhere((r) => r['id'] == widget.initialRequestId);
    if (index > 0) rows.insert(0, rows.removeAt(index));
    return ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(14),
        itemCount: rows.isEmpty ? 2 : rows.length + 1,
        itemBuilder: (context, i) {
          if (i == 0) {
            return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  RentalItemSelector(
                      items: widget.items,
                      selected: _item,
                      onChanged: (id) => setState(() => _item = id)),
                  SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(children: [
                        for (final stage in [
                          'All',
                          'Pending',
                          'Confirmed',
                          'Dispatched',
                          'Returned',
                          'Cancelled',
                          'Expired',
                          'Payment pending'
                        ])
                          Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                  label: Text(stage),
                                  selected: _status == stage,
                                  onSelected: (_) =>
                                      setState(() => _status = stage))),
                      ])),
                  Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: TextField(
                          onChanged: (v) =>
                              setState(() => _query = v.trim().toLowerCase()),
                          decoration: const InputDecoration(
                              prefixIcon: Icon(Icons.search),
                              hintText:
                                  'Request code, name or last 4 digits'))),
                  if (widget.initialRequestId != null &&
                      !widget.rows
                          .any((r) => r['id'] == widget.initialRequestId))
                    const Text('This request is no longer available.'),
                ]);
          }
          if (rows.isEmpty) {
            return Padding(
                padding: const EdgeInsets.all(30),
                child: Center(
                    child: Text(widget.rows.isEmpty
                        ? 'No requests yet'
                        : 'No requests match.')));
          }
          final row = rows[i - 1];
          return RentalRequestCard(
              key: ValueKey(row['id']),
              row: row,
              businessId: widget.businessId,
              focused: row['id'] == widget.initialRequestId,
              onChanged: widget.onChanged);
        });
  }
}

class RentalItemSelector extends StatelessWidget {
  const RentalItemSelector(
      {super.key,
      required this.items,
      required this.selected,
      required this.onChanged});
  final List<RentalRow> items;
  final String? selected;
  final ValueChanged<String?> onChanged;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: [
        ChoiceChip(
            label: const Text('All items'),
            selected: selected == null,
            onSelected: (_) => onChanged(null)),
        for (final item in items)
          Padding(
              padding: const EdgeInsets.only(left: 6),
              child: ChoiceChip(
                  label: Text('${item['name']}'),
                  selected: selected == item['id'],
                  onSelected: (_) => onChanged(item['id']))),
      ]));
}

class RentalRequestCard extends ConsumerStatefulWidget {
  const RentalRequestCard(
      {super.key,
      required this.row,
      required this.businessId,
      required this.onChanged,
      this.focused = false});
  final String? businessId;
  final RentalRow row;
  final Future<void> Function() onChanged;
  final bool focused;
  @override
  ConsumerState<RentalRequestCard> createState() => _RentalRequestCardState();
}

class _RentalRequestCardState extends ConsumerState<RentalRequestCard> {
  bool _busy = false;
  Future<void> _change(String action) async {
    if (_busy) return;
    final row = widget.row;
    final offline = row['offline'] == true;
    final terms = row['rentalTerms'] ?? row['priceBreakdown']?['rentalTerms'];
    final data = await showDialog<RentalRow>(
        context: context,
        builder: (_) => RentalDecision(
            action: action,
            vehicle: terms?['track'] == 'vehicle',
            offline: offline));
    if (!mounted || data == null || _busy) return;
    setState(() => _busy = true);
    try {
      final repo = ref.read(rentalsRepositoryProvider);
      if (offline) {
        await repo.changeCalendar(widget.businessId!, 'offline/${row['id']}',
            {'action': action, ...data});
      } else {
        await repo.decide(row['id'], action, note: data['note']);
      }
      await widget.onChanged();
    } catch (error) {
      if (mounted) {
        showGxSnack(context,
            apiErrorMessage(error, fallback: 'Could not update this booking.'),
            type: GxSnackType.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final offline = row['offline'] == true;
    final price = offline ? row['price'] : row['totalPrice'];
    final breakdown = row['priceBreakdown'] as Map? ?? {};
    final terms = offline ? row['rentalTerms'] as Map? ?? {} : breakdown;
    final packages = RentalPackages.fromItem(
        {'rentalTerms': terms['rentalTerms'] ?? (offline ? terms : {})});
    final last4 = row['phoneLast4'] ?? row['renter']?['phoneLast4'];
    final name = row['clientName'] ?? row['renter']?['name'] ?? 'Customer';
    final stage = rentalStage(row);
    final audit = rentalRows(row['audit']);
    final buffer = row['item']?['bufferMinutes'] ??
        row['bufferMinutes'] ??
        terms['bufferMinutes'] ??
        0;
    final end = rentalTime(row['endTime']);
    final active = activeRental(row);
    final color = switch (stage) {
      'Pending' || 'Payment pending' => Colors.orange.shade900,
      'Expired' || 'Cancelled' => Colors.red.shade800,
      _ => businessAccent(context)
    };
    Widget action(String label, String command, {bool primary = false}) =>
        primary
            ? FilledButton(
                onPressed: _busy ? null : () => _change(command),
                child: Text(label))
            : OutlinedButton(
                onPressed: _busy ? null : () => _change(command),
                child: Text(label));
    return Card(
        color: context.gx.card,
        margin: const EdgeInsets.only(bottom: 14),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(
                color: widget.focused
                    ? businessAccent(context)
                    : context.gx.border,
                width: widget.focused ? 2 : 1)),
        child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                      spacing: 10,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('${row['code'] ?? ''}',
                            style: TextStyle(
                                fontWeight: FontWeight.w800,
                                color: businessAccent(context))),
                        Text(offline ? 'Offline' : 'Gixbee'),
                        DecoratedBox(
                            decoration: BoxDecoration(
                                color: color.withValues(alpha: .10),
                                borderRadius: BorderRadius.circular(16)),
                            child: Padding(
                                padding: const EdgeInsets.symmetric(
                                    vertical: 4, horizontal: 10),
                                child: Text(stage,
                                    style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        color: color)))),
                      ]),
                  const SizedBox(height: 8),
                  Text(
                      '${breakdown['itemName'] ?? row['name'] ?? row['item']?['name'] ?? 'Rental'} × ${row['quantity'] ?? 1}',
                      style: Theme.of(context).textTheme.titleMedium),
                  Text(
                      '$name${last4 == null || last4 == '' ? '' : ' · •••• $last4'}'),
                  Text(rentalSlot(row)),
                  if (row['notes']?.toString().isNotEmpty == true)
                    Text(row['notes']),
                  if (active && buffer > 0 && end != null)
                    Text('Turnaround buffer · $buffer min after return'),
                  if (row['status'] == 'RETURN_PENDING')
                    const Text('Settlement pending'),
                  if (terms['cancellationNote'] != null)
                    Text('Reason · ${terms['cancellationNote']}'),
                  if (terms['pricingMode']?.toString().isNotEmpty == true)
                    Text(packages.label(terms['pricingMode'])),
                  if (terms['tripType'] != null)
                    Text('Trip · ${terms['tripType']}'),
                  if (terms['nightHalt'] == true)
                    const Text('Night halt included'),
                  if (price != null)
                    Text(
                        'Total · ${RentalPackages.money(num.tryParse('$price') ?? 0)}',
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                  if (offline) ...[
                    if (terms['deposit'] != null)
                      Text('Includes ₹${terms['deposit']} refundable deposit'),
                    if (terms['dispatchMeter'] != null)
                      Text(
                          'Meter · ${terms['dispatchMeter']} → ${terms['returnMeter'] ?? '—'}'),
                    if (terms['extraHours'] != null || terms['extraKm'] != null)
                      Text(
                          'Extras · ${terms['extraHours'] ?? 0} h · ${terms['extraKm'] ?? 0} km'),
                  ],
                  if (packages.rates.isNotEmpty)
                    ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        title: const Text('Booking terms'),
                        children: [
                          Text(packages.summary),
                          Text(packages.billing),
                        ]),
                  if (stage == 'Pending' &&
                      row['ownerConfirmationDueAt'] != null)
                    Text(
                        'Respond by ${rentalDateTime(row['ownerConfirmationDueAt'])} IST'),
                  if (_busy) const LinearProgressIndicator(),
                  Wrap(spacing: 8, children: [
                    if (!offline && stage == 'Pending') ...[
                      action('Accept / Confirm', 'confirm', primary: true),
                      action('Cancel / Unavailable', 'reject'),
                    ],
                    if (!offline &&
                        stage == 'Confirmed' &&
                        row['ownerHandedOverAt'] == null &&
                        row['renterCollectedAt'] == null)
                      action('Cancel booking', 'cancel'),
                    if (offline && stage == 'Confirmed') ...[
                      action('Mark Dispatched', 'dispatch', primary: true),
                      action('Cancel', 'cancel'),
                    ],
                    if (offline && stage == 'Dispatched')
                      action('Mark Returned', 'return', primary: true),
                  ]),
                  if (!offline)
                    RentalFulfillmentCard(
                        reservation: row,
                        isOwner: true,
                        onChanged: widget.onChanged),
                  ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: const Text('Change history'),
                      children: [
                        if (audit.isEmpty)
                          Text(
                              'Created · ${rentalDateTime(row['createdAt'])} IST'),
                        for (final event in audit.reversed)
                          ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                  '${event['action']}'.replaceAll('_', ' ')),
                              subtitle: Text([
                                '${rentalDateTime(event['at'])} IST',
                                if (event['by'] != null) '${event['by']}',
                                if ('${event['note'] ?? ''}'.isNotEmpty)
                                  '${event['note']}'
                              ].join(' · '))),
                      ]),
                ])));
  }
}
