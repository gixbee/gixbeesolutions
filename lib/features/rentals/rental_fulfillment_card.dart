import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../repositories/rentals_repository.dart';
import '../../repositories/events_repository.dart'
    show eventMoney, eventError, eventDate;
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_snackbar.dart';
import 'rental_decision.dart';
import 'rental_packages.dart';

/// Both participants see the same saved terms and acknowledge only their side.
class RentalFulfillmentCard extends ConsumerStatefulWidget {
  const RentalFulfillmentCard(
      {super.key,
      required this.reservation,
      required this.isOwner,
      required this.onChanged});
  final Map<String, dynamic> reservation;
  final bool isOwner;
  final Future<void> Function() onChanged;
  @override
  ConsumerState<RentalFulfillmentCard> createState() =>
      _RentalFulfillmentCardState();
}

class _RentalFulfillmentCardState extends ConsumerState<RentalFulfillmentCard> {
  bool _busy = false;
  final _otpCtrl = TextEditingController();

  @override
  void dispose() {
    _otpCtrl.dispose();
    super.dispose();
  }

  Future<void> _ack(String action, String label, String message) async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) =>
            AlertDialog(title: Text(label), content: Text(message), actions: [
              TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Go back')),
              TextButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Confirm')),
            ]));
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(rentalsRepositoryProvider)
          .acknowledge('${widget.reservation['id']}', action);
      await widget.onChanged();
    } catch (e) {
      if (mounted) showGxSnack(context, eventError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _button(String action, String label, String message) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: GxButton(
          label: label,
          filled: false,
          loading: _busy,
          onTap: () => _ack(action, label, message)));

  Future<void> _verifyOtp(String kind) async {
    final code = _otpCtrl.text.trim();
    if (code.length != 4) {
      showGxSnack(context, 'Enter the 4-digit OTP');
      return;
    }
    if (_busy) return;
    try {
      final terms = widget.reservation['priceBreakdown']?['rentalTerms'];
      Map<String, dynamic>? usage;
      if (terms?['track'] != null) {
        usage = await showDialog<Map<String, dynamic>>(
            context: context,
            builder: (_) => RentalDecision(
                action: kind == 'handover' ? 'dispatch' : 'return',
                vehicle: terms['track'] == 'vehicle',
                offline: false));
        if (usage == null || !mounted) return;
      }
      setState(() => _busy = true);
      await ref
          .read(rentalsRepositoryProvider)
          .verifyOtp('${widget.reservation['id']}', kind, code, usage: usage);
      if (!mounted) return;
      _otpCtrl.clear();
      await widget.onChanged();
    } catch (e) {
      if (!mounted) return;
      showGxSnack(context, eventError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.reservation;
    final p = r['priceBreakdown'] as Map? ?? {};
    final owner = widget.isOwner;
    final requiresReadings = p['rentalTerms']?['track'] != null;
    final status = '${r['status']}';
    final ownerDue = DateTime.tryParse('${r['ownerConfirmationDueAt'] ?? ''}');
    final pendingOwner =
        status == 'PENDING' || status == 'PENDING_OWNER_CONFIRMATION';
    final active = status == 'CONFIRMED' ||
        status == 'ACTIVE' ||
        status == 'RETURN_PENDING';
    final handed =
        r['ownerHandedOverAt'] != null || r['renterCollectedAt'] != null;
    final returned =
        r['ownerReturnedAt'] != null && r['renterReturnedAt'] != null;
    final paid = r['ownerPaidAt'] != null || r['renterPaidAt'] != null;
    final advanceRefund = switch (p['refundStatus']) {
      'REFUND_REQUIRED' => 'Advance refund queued',
      'REFUND_PENDING' => 'Advance refund is processing',
      'REFUNDED' => 'Advance refunded',
      'REFUND_FAILED' => 'Advance refund needs support review',
      _ => null,
    };
    final policyRefund = num.tryParse('${p['cancellationRefund'] ?? ''}');
    final advancePaid = r['paymentStatus'] == 'ADVANCE_PAID';
    final directPayment =
        num.tryParse('${r[advancePaid ? 'remainingAmount' : 'totalPrice']}') ??
            0;
    final deposit = num.tryParse('${p['deposit'] ?? 0}') ?? 0;
    final refund = status == 'CANCELLED' && paid
        ? directPayment
        : returned && paid
            ? deposit
            : 0;
    final inWindow =
        !(DateTime.tryParse('${r['startTime']}')?.isAfter(DateTime.now()) ??
                true) &&
            (DateTime.tryParse('${r['endTime']}')?.isAfter(DateTime.now()) ??
                false);
    String state(String key) => r[key] == null ? 'pending' : 'confirmed';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Divider(height: 24),
      Text(
          '${r['quantity'] ?? 1} unit(s) · ${r['fulfillment'] == 'DELIVERY' ? 'Delivery' : 'Pickup'}'),
      if (p['cancellationReason'] == 'OWNER_CONFIRMATION_TIMEOUT')
        const Text('Request expired because the shop did not confirm in time.')
      else if (p['cancellationReason'] == 'OWNER_REJECTED')
        const Text('The shop declined this rental request.')
      else if (pendingOwner && ownerDue != null)
        Text(ownerDue.isAfter(DateTime.now())
            ? 'Shop confirmation due by ${eventDate(ownerDue.toIso8601String())}'
            : 'The shop’s response window has ended.'),
      if ('${r['fulfillmentAddress'] ?? ''}'.isNotEmpty)
        Text('${r['fulfillmentAddress']}'),
      if (p.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text(
            'Rental ${eventMoney(p['rent'])} · Delivery ${eventMoney(p['delivery'])}'),
        Text('Refundable deposit ${eventMoney(p['deposit'])}'),
        if (p['dispatchMeter'] != null)
          Text('Meter · ${p['dispatchMeter']} → ${p['returnMeter'] ?? '—'}'),
        if (p['finalEstimate'] != null) ...[
          Text(
              'Extra hours · ${p['extraHours'] ?? 0}${p['rentalTerms']?['track'] == 'vehicle' ? ' · Extra km ${p['extraKm'] ?? 0}' : ''}'),
          Text(
              'Estimated total including extras · ${RentalPackages.money(num.parse('${p['finalEstimate']}'))}'),
          const Text(
              'Settle any extras directly. No extra payment has been collected in the app.'),
        ],
        if (r['advanceAmount'] != null)
          Text('Advance ${eventMoney(r['advanceAmount'])}'),
        if (advanceRefund != null)
          Text(
            p['cancellationReason'] == 'RENTER_CANCELLED'
                ? '$advanceRefund · ${eventMoney(policyRefund)}'
                : advanceRefund,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        if (status == 'CANCELLED' &&
            advancePaid &&
            policyRefund == 0 &&
            advanceRefund == null)
          const Text(
              'The booking policy does not refund the advance for this cancellation.'),
        Text('${p['depositTerms'] ?? ''}'),
      ],
      if (owner && (status == 'CONFIRMED' || status == 'ACTIVE')) ...[
        const SizedBox(height: 10),
        TextField(
          controller: _otpCtrl,
          keyboardType: TextInputType.number,
          maxLength: 4,
          decoration: InputDecoration(
            counterText: '',
            hintText: status == 'CONFIRMED'
                ? 'Customer pickup OTP'
                : 'Customer return OTP',
          ),
        ),
        GxButton(
          label:
              status == 'CONFIRMED' ? 'Verify pickup OTP' : 'Verify return OTP',
          filled: false,
          height: 40,
          loading: _busy,
          onTap: _busy
              ? null
              : () => _verifyOtp(status == 'CONFIRMED' ? 'handover' : 'return'),
        ),
      ],
      if (active ||
          status == 'COMPLETED' ||
          (status == 'CANCELLED' && paid)) ...[
        const SizedBox(height: 10),
        Text(
            'Handover: owner ${state('ownerHandedOverAt')}, renter ${state('renterCollectedAt')}'),
        Text(
            'Return: owner ${state('ownerReturnedAt')}, renter ${state('renterReturnedAt')}'),
        Text(
            'Payment: owner ${state('ownerPaidAt')}, renter ${state('renterPaidAt')}'),
        if (returned && active)
          const Text(
              'Item returned. Finish payment and deposit acknowledgements to close the rental.'),
      ],
      if (active) ...[
        if (!requiresReadings &&
            !returned &&
            inWindow &&
            r[owner ? 'ownerHandedOverAt' : 'renterCollectedAt'] == null)
          _button(
              'handover',
              owner ? 'I handed over the items' : 'I collected the items',
              'Confirm that ${r['quantity'] ?? 1} unit(s) have been handed over and the condition has been checked together.'),
        if (!requiresReadings &&
            handed &&
            r[owner ? 'ownerReturnedAt' : 'renterReturnedAt'] == null)
          _button(
              'return',
              owner ? 'I received the returned items' : 'I returned the items',
              'Confirm all rented units were returned. Inspect the condition together. Both sides must acknowledge the return.'),
        if (r[owner ? 'ownerPaidAt' : 'renterPaidAt'] == null)
          _button(
              'payment',
              owner ? 'I received full payment' : 'I paid the full amount',
              directPayment == 0 && advancePaid
                  ? 'The advance covered the total. Confirm that no balance is due.'
                  : 'Confirm only after ${owner ? 'receiving' : 'paying'} ${eventMoney(directPayment)} directly. This records your acknowledgement.'),
      ],
      if (refund > 0) ...[
        const SizedBox(height: 8),
        Text(
            'Direct refund ${eventMoney(refund)} · Sent ${state('ownerRefundedAt')} · Received ${state('renterRefundedAt')}'),
        if (r[owner ? 'ownerRefundedAt' : 'renterRefundedAt'] == null)
          _button(
              'refund',
              owner ? 'I sent the refund' : 'I received the refund',
              'Confirm only after ${owner ? 'sending' : 'receiving'} ${eventMoney(refund)} directly. This does not transfer money.'),
      ],
    ]);
  }
}
