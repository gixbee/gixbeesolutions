import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import '../../core/config/app_config.dart';
import '../../repositories/auth_repository.dart';
import '../../repositories/payments_repository.dart';
import '../../repositories/rentals_repository.dart';
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../shared/widgets/gx_sheet.dart';
import '../../shared/widgets/gx_pressable.dart';
import '../../theme.dart';
import 'rental_fulfillment_card.dart';
import 'rental_packages.dart';
import 'rental_schedule.dart';

class MyRentalsScreen extends ConsumerStatefulWidget {
  const MyRentalsScreen({super.key, this.initialReservationId});

  /// When set (e.g. from Activity), opens that reservation after load.
  final String? initialReservationId;

  @override
  ConsumerState<MyRentalsScreen> createState() => _MyRentalsScreenState();
}

class _MyRentalsScreenState extends ConsumerState<MyRentalsScreen> {
  static const _pageSize = 50;
  List<RentalRow> _reservations = const [];
  bool _loading = false;
  bool _failed = false;
  bool _paying = false;
  bool _hasMore = false;
  int _offset = 0;
  String? _focusId;
  Razorpay? _razorpay;

  @override
  void initState() {
    super.initState();
    _focusId = widget.initialReservationId?.trim();
    _load();
  }

  @override
  void dispose() {
    _razorpay?.clear();
    super.dispose();
  }

  Future<void> _load({bool more = false}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final repo = ref.read(rentalsRepositoryProvider);
      final records = <String, RentalRow>{
        if (more)
          for (final row in _reservations) row['id'].toString(): row,
      };
      var offset = more ? _offset : 0;
      bool hasMore;
      // Follow deep links beyond page one, and retain already loaded pages
      // after a cancellation, payment or handover acknowledgement.
      do {
        final rows = await repo.myReservations(offset: offset);
        if (!mounted) return;
        final previous = records.length;
        for (final row in rows) {
          records[row['id'].toString()] = row;
        }
        offset += rows.length;
        hasMore = rows.length == _pageSize && previous < records.length;
      } while (hasMore &&
          (offset < _offset ||
              (_focusId?.isNotEmpty == true &&
                  !records.containsKey(_focusId))));
      setState(() {
        _reservations = records.values.toList();
        _hasMore = hasMore;
        _offset = offset;
      });
      final selected = records[_focusId];
      _focusId = null;
      if (selected != null) _showReservationDetailSheet(selected);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _showReservationDetailSheet(RentalRow row) => showGxSheet<void>(
        context,
        child: Builder(builder: (sheet) {
          final status = rentalStage(row);
          final due =
              DateTime.tryParse('${row['ownerConfirmationDueAt'] ?? ''}');
          final canCancel = (status == 'Pending'
                  ? due == null || due.isAfter(DateTime.now())
                  : status == 'Payment pending' || status == 'Confirmed') &&
              row['ownerHandedOverAt'] == null &&
              row['renterCollectedAt'] == null;
          final otp = switch (row['status']) {
            'CONFIRMED' => row['handoverOtp'],
            'ACTIVE' || 'RETURN_PENDING' => row['returnOtp'],
            _ => null,
          };
          final reason = row['priceBreakdown']?['cancellationNote'];
          return SingleChildScrollView(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _RequestSummary(row),
              if (reason != null) Text('Reason · $reason'),
              if (status == 'Payment pending' && row['holdExpiresAt'] != null)
                Text(
                    'Pay before ${rentalDateTime(row['holdExpiresAt'])} IST to send your request.'),
              if (row['paymentStatus'] == 'ADVANCE_PAID' &&
                  status != 'Cancelled' &&
                  status != 'Expired')
                Text('Advance received · ${_amount(row['advanceAmount'])}',
                    style: TextStyle(color: context.gxSuccessInk)),
              if (canCancel)
                TextButton(
                  onPressed: () {
                    Navigator.pop(sheet);
                    _cancel(row);
                  },
                  child: Text('Cancel reservation',
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
                ),
              if (status == 'Payment pending')
                GxButton(
                  label: 'Pay advance ${_amount(row['advanceAmount'])}',
                  loading: _paying,
                  onTap: () {
                    Navigator.pop(sheet);
                    _payAdvance(row);
                  },
                ),
              if (otp != null && otp.toString().isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                    status == 'Confirmed'
                        ? 'Pickup OTP $otp — show this at the store'
                        : 'Return OTP $otp',
                    style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: context.gxSuccessInk)),
              ],
              RentalFulfillmentCard(
                key: ValueKey(row['id']),
                reservation: row,
                isOwner: false,
                onChanged: () async {
                  if (sheet.mounted) Navigator.pop(sheet);
                  if (mounted) await _load();
                },
              ),
            ]),
          );
        }),
      );

  Future<void> _cancel(Map<String, dynamic> r) async {
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
              title: const Text('Cancel reservation?'),
              content: const Text(
                  'This releases your reserved units. If you paid an advance through Gixbee, the booking’s cancellation policy determines the refund. Any payment made directly to the shop is handled with the shop.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('Keep rental')),
                TextButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('Cancel rental'))
              ],
            ));
    if (confirmed != true || !mounted) return;
    try {
      await ref
          .read(rentalsRepositoryProvider)
          .decide(r['id'].toString(), 'cancel');
      if (mounted) {
        showGxSnack(context, 'Reservation cancelled',
            type: GxSnackType.success);
        _load();
      }
    } catch (e) {
      if (mounted) {
        showGxSnack(context, 'Could not cancel: $e', type: GxSnackType.error);
      }
    }
  }

  Future<void> _payAdvance(RentalRow r) async {
    if (_paying) return;
    final hold = DateTime.tryParse('${r['holdExpiresAt'] ?? ''}');
    if (hold != null && !hold.isAfter(DateTime.now())) {
      showGxSnack(context, 'Your payment window has ended.');
      await _load();
      return;
    }
    setState(() => _paying = true);
    try {
      final order = await ref
          .read(rentalsRepositoryProvider)
          .createAdvanceOrder(r['id'].toString());
      if (!mounted) return;
      _razorpay ??= Razorpay()
        ..on(Razorpay.EVENT_PAYMENT_SUCCESS,
            (PaymentSuccessResponse response) async {
          if (!mounted) return;
          final confirmed = await ref
              .read(paymentsRepositoryProvider)
              .confirmCapturedPayment(response.orderId, response.paymentId);
          if (!mounted) return;
          setState(() => _paying = false);
          if (confirmed) {
            showGxSnack(context, 'Advance received — waiting for the store',
                type: GxSnackType.success);
          } else {
            showGxSnack(context, 'Advance payment is being confirmed.');
          }
          _load();
        })
        ..on(Razorpay.EVENT_PAYMENT_ERROR, (PaymentFailureResponse response) {
          if (!mounted) return;
          setState(() => _paying = false);
          showGxSnack(context, response.message ?? 'Payment failed',
              type: GxSnackType.error);
          _load();
        })
        ..on(Razorpay.EVENT_EXTERNAL_WALLET, (_) {
          if (mounted) setState(() => _paying = false);
        });
      _razorpay!.open({
        'key': order['keyId'] ?? AppConfig.razorpayKey,
        'order_id': order['orderId'],
        'amount': order['amount'],
        'currency': order['currency'] ?? 'INR',
        'name': 'Gixbee Rentals',
      });
    } catch (e) {
      if (mounted) {
        setState(() => _paying = false);
        showGxSnack(context, 'Could not start advance payment: $e',
            type: GxSnackType.error);
        _load();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // The API identifies the renter from the session. The masked number
    // only identifies the current account and is never a lookup credential.
    final phone = ref
            .watch(currentUserProvider)
            .value
            ?.phone
            .replaceAll(RegExp(r'\D'), '') ??
        '';
    return Scaffold(
      backgroundColor: context.gx.bg,
      appBar: AppBar(
        backgroundColor: context.gx.card,
        foregroundColor: context.gx.ink,
        centerTitle: true,
        title: const Text('My requests',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView.separated(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            itemCount: 1 +
                _reservations.length +
                (_hasMore || _reservations.isEmpty ? 1 : 0),
            separatorBuilder: (_, __) => const SizedBox(height: 12),
            itemBuilder: (context, index) {
              if (index == 0) {
                return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (phone.length >= 4) ...[
                        Text(
                            'Your mobile number · •••••• ${phone.substring(phone.length - 4)}',
                            style: TextStyle(
                                color: context.gxMutedInk,
                                fontWeight: FontWeight.w600)),
                        const SizedBox(height: 10),
                      ],
                      GxButton(
                        icon: Icons.refresh,
                        label: 'Show my bookings',
                        height: 46,
                        filled: false,
                        onTap: _loading ? null : _load,
                      ),
                      if (_loading) const LinearProgressIndicator(),
                      if (_failed) ...[
                        const SizedBox(height: 12),
                        Text('Couldn’t load your requests. Please try again.',
                            style: TextStyle(
                                color: Theme.of(context).colorScheme.error)),
                      ],
                    ]);
              }
              if (_reservations.isEmpty) {
                if (_loading || _failed) return const SizedBox.shrink();
                return Container(
                  padding: const EdgeInsets.all(28),
                  decoration: _card(context),
                  child: Column(children: [
                    Icon(Icons.assignment_outlined,
                        size: 36, color: context.gxMutedInk),
                    const SizedBox(height: 8),
                    const Text('No bookings yet for this account.'),
                  ]),
                );
              }
              if (index > _reservations.length) {
                return TextButton(
                  onPressed: _loading ? null : () => _load(more: true),
                  child: const Text('Show older requests'),
                );
              }
              final row = _reservations[index - 1];
              return GxPressable(
                key: ValueKey(row['id']),
                onTap: _loading || _paying
                    ? null
                    : () => _showReservationDetailSheet(row),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: _card(context),
                  child: _RequestSummary(row),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  BoxDecoration _card(BuildContext context) => BoxDecoration(
        color: context.gx.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.gx.border),
      );
}

String _amount(dynamic value) {
  final amount = num.tryParse('$value');
  return amount == null ? '—' : RentalPackages.money(amount);
}

class _RequestSummary extends StatelessWidget {
  const _RequestSummary(this.row);
  final RentalRow row;

  @override
  Widget build(BuildContext context) {
    final item = row['item'] as Map? ?? {};
    final breakdown = row['priceBreakdown'] as Map? ?? {};
    final terms =
        RentalPackages.fromItem({'rentalTerms': breakdown['rentalTerms']});
    final code = '${row['code'] ?? ''}'.trim();
    final provider = '${item['businessName'] ?? ''}'.trim();
    final stage = rentalStage(row);
    final (color, status) = switch (stage) {
      'Pending' || 'Payment pending' => (context.gxWarningInk, stage),
      'Confirmed' => (context.gxSuccessInk, 'Confirmed'),
      'Dispatched' => (context.gxSuccessInk, 'Out with you'),
      'Returned' => (
          context.gxInfoInk,
          row['status'] == 'RETURN_PENDING' ? 'Returned — settling' : 'Returned'
        ),
      'Cancelled' when row['status'] == 'REJECTED' => (
          Theme.of(context).colorScheme.error,
          'Declined'
        ),
      'Cancelled' || 'Expired' => (Theme.of(context).colorScheme.error, stage),
      _ => (context.gxMutedInk, stage),
    };
    final mode = breakdown['pricingMode'];
    final quantity = row['quantity'] ?? 1;
    final rate = [
      _amount(row['totalPrice']),
      if (mode != null) terms.label(mode),
      if (quantity != 1) '$quantity units',
      if (terms.isVehicle) ...[
        terms.terms['rentalMode'] == 'self_drive'
            ? 'Self-drive'
            : 'With driver',
        if (breakdown['tripType'] == 'outstation') 'Outstation',
        if (breakdown['nightHalt'] == true) 'Night halt included',
      ],
    ];
    final secondary =
        TextStyle(color: context.gxMutedInk, fontSize: 13, height: 1.45);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
          width: double.infinity,
          child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              runSpacing: 6,
              children: [
                if (code.isNotEmpty)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                        color: context.gxSuccessSurface,
                        borderRadius: BorderRadius.circular(8)),
                    child: Text(code,
                        style: TextStyle(
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.w800,
                            color: context.gxSuccessInk)),
                  ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                      color: color.withValues(alpha: .1),
                      borderRadius: BorderRadius.circular(20)),
                  child: Text(status,
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: color)),
                ),
              ])),
      const SizedBox(height: 8),
      Text('${breakdown['itemName'] ?? item['name'] ?? 'Rental'}',
          style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: context.gx.ink)),
      if (provider.isNotEmpty) Text(provider, style: secondary),
      const SizedBox(height: 4),
      Text(rentalSlot(row), style: secondary),
      const SizedBox(height: 6),
      Row(children: [
        Expanded(
            child: Text(rate.join(' · '),
                style: TextStyle(
                    color: context.gxSuccessInk,
                    fontSize: 15,
                    fontWeight: FontWeight.w800))),
        Icon(Icons.chevron_right, color: context.gxMutedInk, size: 20),
      ]),
    ]);
  }
}
