import 'package:flutter/material.dart';

import '../../shared/widgets/gx_button.dart';
import '../../theme.dart';
import 'my_rentals_screen.dart';
import 'rental_flow_bar.dart';
import 'rental_packages.dart';
import 'rental_schedule.dart';

/// A successful POST can create either an advance hold or an owner request.
/// Always show the server's amounts and deadlines for the actual next step.
class RentalRequestReceipt extends StatelessWidget {
  const RentalRequestReceipt(
      {super.key, required this.booking, required this.item});
  final RentalRow booking, item;

  @override
  Widget build(BuildContext context) {
    final held = rentalStage(booking) == 'Payment pending';
    final provider = item['vendorName'] ?? 'The provider';
    final breakdown = booking['priceBreakdown'];
    final terms = breakdown?['rentalTerms'] ?? item['rentalTerms'];
    final status = rentalStage(booking);
    final entries = {
      'Item': breakdown?['itemName'] ?? item['name'],
      if (terms?['track'] == 'vehicle')
        'Rental type':
            terms['rentalMode'] == 'self_drive' ? 'Self-drive' : 'With driver',
      'When': rentalSlot(booking),
      'Quantity': booking['quantity'] ?? 1,
      if (num.tryParse('${booking['totalPrice']}') case final amount?)
        'Estimate': RentalPackages.money(amount),
      if (held && booking['advanceAmount'] != null)
        'Advance due':
            RentalPackages.money(num.parse('${booking['advanceAmount']}')),
      'Status': status == 'Pending' ? 'Pending owner confirmation' : status,
      if (held && booking['holdExpiresAt'] != null)
        'Hold expires': '${rentalDateTime(booking['holdExpiresAt'])} IST',
      if (!held && booking['ownerConfirmationDueAt'] != null)
        'Confirm by':
            '${rentalDateTime(booking['ownerConfirmationDueAt'])} IST',
    };
    return Scaffold(
      backgroundColor: context.gx.bg,
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          const RentalFlowBar(step: 5),
          const SizedBox(height: 24),
          Icon(held ? Icons.schedule_rounded : Icons.check_circle_rounded,
              size: 72,
              color: held ? context.gxWarningInk : context.gxSuccessInk),
          const SizedBox(height: 12),
          Text(held ? 'Slot held' : 'Request sent',
              textAlign: TextAlign.center,
              style: Theme.of(context)
                  .textTheme
                  .headlineSmall
                  ?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 12),
          SelectableText('Request ${booking['code'] ?? booking['id'] ?? ''}',
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: context.gxInfoInk,
                  fontWeight: FontWeight.w800,
                  fontSize: 16)),
          const SizedBox(height: 12),
          Text(
              held
                  ? 'Pay the advance in My requests before the hold expires so $provider can confirm your slot.'
                  : '$provider will review your request. Track its status in My requests.',
              textAlign: TextAlign.center),
          const SizedBox(height: 16),
          Card(
            margin: EdgeInsets.zero,
            color: context.gx.card,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Column(children: [
                for (final entry in entries.entries) ...[
                  if (entry.key != 'Item') const Divider(height: 1),
                  Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                                flex: 2,
                                child: Text(entry.key,
                                    style:
                                        TextStyle(color: context.gxMutedInk))),
                            Expanded(
                                flex: 3,
                                child: Text('${entry.value}',
                                    textAlign: TextAlign.right,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700))),
                          ])),
                ],
              ]),
            ),
          ),
        ]),
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          GxButton(
              label: 'Find more rentals',
              filled: !held,
              onTap: () => Navigator.pop(context)),
          const SizedBox(height: 10),
          GxButton(
              label: 'View my requests',
              filled: held,
              onTap: () {
                Navigator.of(context).pushReplacement(MaterialPageRoute(
                  builder: (_) =>
                      MyRentalsScreen(initialReservationId: booking['id']),
                ));
              }),
        ]),
      ),
    );
  }
}
