import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import '../../repositories/auth_repository.dart';
import '../../repositories/business_repository.dart';
import '../../repositories/matching_repository.dart';
import '../../repositories/events_repository.dart' show eventMoney, eventError, eventDate;
import '../../services/journey_tracker.dart';
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../shared/widgets/access_guard.dart';
import '../business/hiring_location_pay.dart' show workModesLabel, workSchedulesLabel;

String paymentStateMessage(String status) => switch (status) {
  'CREDITED' => 'Payment confirmed. Your purchase is ready.',
  'EXPIRED' => 'This checkout has expired. Start a new purchase.',
  'REFUND_REQUIRED' || 'REFUND_PENDING' => 'Your refund is in progress.',
  'REFUNDED' => 'This payment has been refunded.',
  'PROCESSING' => 'Payment received. Confirmation is in progress.',
  'CREATED' => 'Awaiting payment confirmation.',
  _ => 'This order is unavailable. Check its status before paying.',
};

class PendingPaymentsScreen extends ConsumerStatefulWidget {
  const PendingPaymentsScreen({super.key});
  @override
  ConsumerState<PendingPaymentsScreen> createState() => _PendingPaymentsScreenState();
}

class _PendingPaymentsScreenState extends ConsumerState<PendingPaymentsScreen> {
  List<Map<String, dynamic>>? _orders;
  String? _error;
  bool _busy = false;
  Razorpay? _razorpay;
  final _confirmedOrders = <String>{};
  Map<String, dynamic>? _resumedOrder;

  // Only an explicit check or verification may complete a journey. Refreshing
  // the list or resuming a subscription/renewal must never create a new one.
  void _recordConfirmation(
      Map<String, dynamic> order, Map<String, dynamic> result) {
    if (!mounted || result['status'] != 'CREDITED') return;
    final id = order['orderId'];
    if (id is! String || !_confirmedOrders.add(id)) return;
    final request = result['hiringRequestId'];
    if (order['purpose'] == 'SHOP_SUBSCRIPTION' || order['purpose'] == 'SERVICE_SUBSCRIPTION') {
      final business = order['meta']?['businessId'];
      if (business is String) {
        if (order['purpose'] == 'SERVICE_SUBSCRIPTION') {
          ref.invalidate(serviceSubscriptionProvider(business));
        } else {
          ref.invalidate(shopSubscriptionProvider(business));
        }
        ref.invalidate(businessOperatorsProvider(business));
      }
    } else if (order['purpose'] == 'HIRING_MATCH_FEE' &&
        request is String &&
        request.isNotEmpty) {
      ref.read(journeyTrackerProvider)
        ..track('hire_service', 'request_submitted', selection: request)
        ..track('hire_service', 'search_started', selection: request);
    } else if (order['purpose'] == 'EXTRA_JOB_TYPE_FEE' &&
        order['meta'] is Map &&
        order['meta']['renewPreferenceId'] == null) {
      ref.read(journeyTrackerProvider).track('find_job', 'profile_saved');
    }
  }

  Future<String> _checkStatus(Map<String, dynamic> order) async {
    final result = await ref
        .read(matchingRepositoryProvider)
        .paymentStatusDetails('${order['orderId']}');
    _recordConfirmation(order, result);
    return '${result['status']}';
  }

  @override
  void initState() { super.initState(); _load(); }
  @override
  void dispose() { _razorpay?.clear(); super.dispose(); }

  Future<void> _load() async {
    if (!mounted) return;
    try {
      final orders = await ref.read(matchingRepositoryProvider).pendingPayments();
      if (mounted) setState(() { _orders = orders; _error = null; });
    } catch (e) { if (mounted) setState(() => _error = eventError(e)); }
  }

  String _hiringSummary(Map<dynamic, dynamic> meta) {
    final terms = meta['hiringTerms'] as Map?;
    final arrangements = workModesLabel(meta);
    final candidates = meta['candidatePackage'];
    final min = meta['salaryMin'];
    final max = meta['salaryMax'] ?? meta['salaryOffered'];
    final period = switch (meta['salaryPeriod']) {
      'HOURLY' => '/hour',
      'DAILY' => '/day',
      'WEEKLY' => '/week',
      'MONTHLY' => '/month',
      'PER_JOB' => '/job',
      _ => '',
    };
    final pay = min != null && num.tryParse('$min') != num.tryParse('$max')
        ? '${eventMoney(min)}–${eventMoney(max)}'
        : eventMoney(max);
    return [
      [
        if (meta['vacancies'] != null) "${meta['vacancies']} vacancies",
        if (arrangements != null) arrangements,
        if (meta['location'] != null && meta['location'] != arrangements)
          meta['location'].toString(),
      ].join(' · '),
      if (candidates != null)
        'Package: Up to $candidates interested candidates',
      if (workSchedulesLabel(terms) case final String schedule) schedule,
      if (terms?['internshipPay'] == 'UNPAID')
        'Unpaid internship'
      else if (max != null)
        '${terms?['internshipPay'] == 'PAID' ? 'Stipend' : 'Pay'}: $pay$period',
      if (candidates != null && meta['fee'] != null)
        'Hiring Coins to reserve at publication: ${meta['fee']}',
      'Wallet coins held for this checkout: ${num.tryParse('${meta['creditApplied']}')?.toInt() ?? 0}',
    ].where((line) => line.isNotEmpty).join('\n');
  }

  Future<void> _resume(Map<String, dynamic> order) async {
    if (_busy) return;
    final meta = order['meta'] as Map? ?? {};
    // Status checks and settlement remain available for prior payments.
    // Opening a saved checkout must match the access check for a new order.
    final scope = switch (order['purpose']) {
      'HIRING_MATCH_FEE' => 'hire_service',
      'SHOP_SUBSCRIPTION' || 'SERVICE_SUBSCRIPTION' => 'business',
      'EXTRA_JOB_TYPE_FEE' => 'find_job',
      'PLATFORM_PLAN' => switch (meta['family']) {
        'CAREER' => 'find_job',
        'HIRING' => 'hire_service',
        _ => 'business',
      },
      _ => null,
    };
    if (scope != null && !allowModuleAccess(context, ref, scope)) return;
    final summary = switch (order['purpose']) {
      'SHOP_COUPON_COINS' => 'Buy 2 shop coins. You can claim a coupon separately once payment is confirmed.',
      'SHOP_SUBSCRIPTION' || 'SERVICE_SUBSCRIPTION' => '${meta['businessName']} · ${switch (meta['action']) {
        'UPGRADE' => 'Prorated upgrade, keeping your existing expiry',
        'RENEW' => 'Renew for ${meta['validityDays']} days',
        _ => 'Subscribe for ${meta['validityDays']} days',
      }}',
      'HIRING_MATCH_FEE' => _hiringSummary(meta),
      'PLATFORM_PLAN' => '${meta['days']} days of plan access',
      _ => 'Career profile: ${meta['durationDays'] ?? 30} days of matching access',
    };
    final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('Resume saved payment?'), content: SingleChildScrollView(child: Text(
        '${meta['jobType'] ?? meta['planName'] ?? ''}\nPay ${eventMoney((num.tryParse('${order['amount']}') ?? 0) / 100)}\n\n'
        '$summary\n\n'
        'This uses the saved order and its original details. If you have already paid, check confirmation first.')),
      actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Go back')),
        TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Resume'))],
    ));
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final status = await _checkStatus(order);
      if (status != 'CREATED') {
        await _load();
        if (mounted) showGxSnack(context, paymentStateMessage(status));
        if (mounted) setState(() => _busy = false);
        return;
      }
      if (!mounted) return;
      if (scope != null && !allowModuleAccess(context, ref, scope)) {
        setState(() => _busy = false);
        return;
      }
      final user = ref.read(currentUserProvider).value;
      _razorpay ??= Razorpay()
        ..on(Razorpay.EVENT_PAYMENT_SUCCESS, _paid)
        ..on(Razorpay.EVENT_PAYMENT_ERROR, (PaymentFailureResponse response) {
          if (mounted) { setState(() => _busy = false); showGxSnack(context, 'Payment was not completed. The order is saved.'); }
        })
        ..on(Razorpay.EVENT_EXTERNAL_WALLET, (_) { if (mounted) setState(() => _busy = false); });
      _resumedOrder = order;
      _razorpay!.open({'key': order['keyId'], 'order_id': order['orderId'], 'amount': order['amount'],
        'currency': 'INR', 'name': 'Gixbee', 'description': '${meta['jobType'] ?? meta['planName'] ?? 'Saved payment'}',
        'prefill': {'contact': user?.phone ?? '', 'email': user?.email ?? ''}});
    } catch (e) {
      if (mounted) { setState(() => _busy = false); showGxSnack(context, eventError(e)); }
    }
  }

  Future<void> _paid(PaymentSuccessResponse response) async {
    if (!mounted) return;
    try {
      final order = response.orderId; final payment = response.paymentId;
      if (order == null || payment == null) throw StateError('Missing payment reference');
      final result = await ref
          .read(matchingRepositoryProvider)
          .verifyPaymentDetails(order, payment);
      final status = result['status'];
      final resumed = _resumedOrder;
      if (resumed != null && resumed['orderId'] == order) {
        _recordConfirmation(resumed, result);
      }
      if (mounted) {
        showGxSnack(context, switch (status) {
          'CREDITED' => 'Payment confirmed. Your purchase is ready.',
          'REFUND_REQUIRED' || 'REFUND_PENDING' => 'This checkout expired. Your refund is being processed.',
          'REFUNDED' => 'This checkout expired and your payment was refunded.',
          _ => 'Payment confirmation is pending.',
        });
      }
    } catch (_) {
      if (mounted) showGxSnack(context, 'Payment confirmation is still pending. Your order is saved; check again shortly.');
    } finally {
      await _load(); if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Pending payments'), actions: [IconButton(onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh))]),
    body: _orders == null ? Center(child: _error == null ? const CircularProgressIndicator()
      : Column(mainAxisSize: MainAxisSize.min, children: [Text(_error!), TextButton(onPressed: _load, child: const Text('Try again'))]))
      : RefreshIndicator(onRefresh: _load, child: ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.all(20), children: [
        if (_error != null) Text(_error!),
        const Text('Resume checkout or check an unconfirmed payment. Hiring Coins are released when an expired checkout is verified as unpaid.'),
        const SizedBox(height: 16),
        if (_orders!.isEmpty) const Text('No pending payments.'),
        for (final order in _orders!) Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${order['meta']?['jobType'] ?? order['meta']?['planName'] ?? 'Saved purchase'}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          Text(switch (order['purpose']) {
            'SHOP_COUPON_COINS' => '2 shop coupon coins',
            'SHOP_SUBSCRIPTION' => 'Shop subscription · ${order['meta']?['businessName']}',
            'SERVICE_SUBSCRIPTION' => 'Service subscription · ${order['meta']?['businessName']}',
            'HIRING_MATCH_FEE' => 'Hiring match fee',
            'PLATFORM_PLAN' => 'Plan purchase',
            _ => 'Career profile access',
          }),
          Text(eventMoney((num.tryParse('${order['amount']}') ?? 0) / 100)),
          Text(eventDate(order['createdAt'])), const SizedBox(height: 12),
          GxButton(label: 'Resume payment', onTap: _busy ? null : () => _resume(order)),
          TextButton(onPressed: _busy ? null : () async {
            try {
              final status = await _checkStatus(order);
              if (context.mounted) showGxSnack(context, paymentStateMessage(status));
              await _load();
            } catch (e) { if (context.mounted) showGxSnack(context, eventError(e)); }
          }, child: const Text('Check confirmation')),
        ]))),
      ])),
  );
}
