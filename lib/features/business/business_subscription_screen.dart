import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';

import '../../repositories/auth_repository.dart';
import '../../repositories/business_repository.dart';
import '../../repositories/matching_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/models/business_subscription.dart';
import '../../shared/models/service_subscription.dart';
import '../../shared/models/shop_subscription.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../jobs/pending_payments_screen.dart';

class BusinessSubscriptionScreen extends ConsumerStatefulWidget {
  const BusinessSubscriptionScreen({super.key, required this.business});
  final Business business;

  @override
  ConsumerState<BusinessSubscriptionScreen> createState() =>
      _BusinessSubscriptionScreenState();
}

class _BusinessSubscriptionScreenState
    extends ConsumerState<BusinessSubscriptionScreen> {
  Razorpay? _gateway;
  String? _orderId;
  bool _busy = false;
  bool get _service => widget.business.type == 'SERVICE';
  String get _id => widget.business.id;

  @override
  void dispose() {
    _gateway?.clear();
    super.dispose();
  }

  void _refresh() {
    if (_service) {
      ref.invalidate(serviceSubscriptionProvider(_id));
    } else {
      ref.invalidate(shopSubscriptionProvider(_id));
    }
    ref.invalidate(businessOperatorsProvider(_id));
  }

  void _finish(String message, {bool success = false}) {
    if (!mounted) return;
    _orderId = null;
    setState(() => _busy = false);
    _refresh();
    showGxSnack(context, message,
        type: success ? GxSnackType.success : GxSnackType.info);
  }

  Future<void> _paid(PaymentSuccessResponse response) async {
    if (!mounted) return;
    try {
      final order = response.orderId;
      final payment = response.paymentId;
      if (order == null || order != _orderId || payment == null) {
        throw StateError('Missing payment reference');
      }
      final status = await ref
          .read(matchingRepositoryProvider)
          .verifyPayment(order, payment);
      _finish(paymentStateMessage(status), success: status == 'CREDITED');
    } catch (_) {
      _finish(
          'Payment confirmation is pending. Check Pending payments before trying again.');
    }
  }

  String _terms(BusinessSubscription<BusinessPlan> sub, BusinessPlan plan) =>
      switch (plan.action) {
        'UPGRADE' =>
          'Pay the difference for the time left on ${sub.current.name}, rounded up to the next rupee. Your expiry stays ${businessDate(sub.expiresAt!)}.',
        'RENEW' =>
          'Add ${plan.days} days to your current plan, starting at its expiry on ${businessDate(sub.expiresAt!)}.',
        _ =>
          'Your plan starts after payment confirmation and lasts ${plan.days} days.',
      };

  Future<void> _checkout(BusinessSubscription<BusinessPlan> sub,
      BusinessPlan plan, String action) async {
    if (_busy || !plan.purchasable || widget.business.status != 'VERIFIED') {
      return;
    }
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
              title: Text('$action ${plan.name}?'),
              content: SingleChildScrollView(
                  child:
                      Text('${widget.business.name}\n\n${_terms(sub, plan)}')),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('Cancel')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: Text('Pay ${businessPrice(plan.amountPaise!)}')),
              ],
            ));
    if (!mounted || confirmed != true) return;
    setState(() => _busy = true);
    try {
      final order = await ref
          .read(businessRepositoryProvider)
          .createSubscriptionOrder(_id, plan, sub.grantId);
      if (!mounted) return;
      _orderId = order['orderId'] as String?;
      if (_orderId == null ||
          order['amount'] != plan.amountPaise ||
          order['currency'] != 'INR' ||
          order['keyId'] == null) {
        _finish(
            'The checkout details changed. Refresh your plan before paying.');
        return;
      }
      _gateway ??= Razorpay()
        ..on(Razorpay.EVENT_PAYMENT_SUCCESS, _paid)
        ..on(Razorpay.EVENT_PAYMENT_ERROR, (PaymentFailureResponse _) {
          _finish(
              'Payment did not complete. You can resume it from Pending payments.');
        })
        ..on(Razorpay.EVENT_EXTERNAL_WALLET, (_) {
          _finish('Check Pending payments to confirm your payment.');
        });
      final user = ref.read(currentUserProvider).value;
      _gateway!.open({
        'key': order['keyId'],
        'order_id': _orderId,
        'amount': order['amount'],
        'currency': order['currency'],
        'name': 'Gixbee',
        'description': '${widget.business.name} · $action ${plan.name}',
        'prefill': {'contact': user?.phone ?? '', 'email': user?.email ?? ''},
      });
    } catch (error) {
      _finish(apiErrorMessage(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<BusinessSubscription<BusinessPlan>> subscription = _service
        ? ref.watch(serviceSubscriptionProvider(_id))
        : ref.watch(shopSubscriptionProvider(_id));
    return BusinessWorkspace(
        builder: (context) => Scaffold(
              appBar: AppBar(
                  title: Text(_service ? 'Service plans' : 'Shop plans'),
                  actions: [
                    IconButton(
                        tooltip: 'Pending payments',
                        icon: const Icon(Icons.receipt_long_outlined),
                        onPressed: _busy
                            ? null
                            : () async {
                                await Navigator.push(
                                    context,
                                    MaterialPageRoute<void>(
                                        builder: (_) =>
                                            const PendingPaymentsScreen()));
                                if (mounted) _refresh();
                              }),
                    IconButton(
                        tooltip: 'Refresh plans',
                        icon: const Icon(Icons.refresh),
                        onPressed: _busy ? null : _refresh),
                  ]),
              body: subscription.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (error, _) => Center(
                    child: TextButton(
                        onPressed: _refresh,
                        child: Text('${apiErrorMessage(error)}\nTry again'))),
                data: (sub) => SafeArea(
                    child: Center(
                        child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1120),
                            child: ListView(
                                padding: const EdgeInsets.all(16),
                                children: [
                                  _summary(context, sub),
                                  if (_busy) const LinearProgressIndicator(),
                                  const SizedBox(height: 16),
                                  Text('Choose a plan',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleLarge),
                                  const SizedBox(height: 8),
                                  if (widget.business.status != 'VERIFIED')
                                    Text(_service
                                        ? 'Paid plans are available once your business is verified.'
                                        : 'Paid plans are available once your shop is verified.'),
                                  LayoutBuilder(builder: (_, constraints) {
                                    final columns = constraints.maxWidth >= 960
                                        ? 3
                                        : constraints.maxWidth >= 640
                                            ? 2
                                            : 1;
                                    return Wrap(
                                        spacing: 12,
                                        runSpacing: 12,
                                        children: [
                                          for (final plan in sub.plans)
                                            SizedBox(
                                                width: (constraints.maxWidth -
                                                        (columns - 1) * 12) /
                                                    columns,
                                                child:
                                                    _plan(context, sub, plan)),
                                        ]);
                                  }),
                                  const SizedBox(height: 14),
                                  Text(_service
                                      ? 'One plan covers all services of this business. When a paid plan expires you return to Free. Your listings, packages and photos stay visible. Deactivate excess packages before adding new ones.'
                                      : 'Plans apply to this shop only. Paid plans return to Free on expiry unless you renew. Listing details, photos and coupon history are kept. Daily limits reset at midnight in India.'),
                                ])))),
              ),
            ));
  }

  Widget _summary(
      BuildContext context, BusinessSubscription<BusinessPlan> sub) {
    final plan = sub.current;
    final theme = Theme.of(context);
    return Card(
        margin: EdgeInsets.zero,
        color: theme.colorScheme.primaryContainer,
        child: Padding(
            padding: const EdgeInsets.all(18),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(widget.business.name, style: theme.textTheme.titleMedium),
              Text(
                  '${plan.name} · ${sub.status == 'ACTIVE' ? 'Active' : 'No expiry'}',
                  style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: theme.colorScheme.primary)),
              if (sub.status == 'EXPIRED')
                Text(
                    '${businessPlanName(sub.lastPlan ?? 'Paid plan')} expired${sub.expiresAt == null ? '' : ' on ${businessDate(sub.expiresAt!)}'}'),
              if (sub.status == 'ACTIVE' && sub.startsAt != null)
                Text('Started ${businessDate(sub.startsAt!)}'),
              if (sub.status == 'ACTIVE' && sub.expiresAt != null)
                Text('Expires ${businessDate(sub.expiresAt!)}'),
              const Divider(height: 24),
              if (sub is ServiceSubscription && plan is ServicePlan) ...[
                Text(
                    'Active service packages   ${sub.packages} / ${plan.packages}'),
                Text('Business photos   ${sub.photos} / ${plan.photos}'),
                if (sub.packages > plan.packages)
                  const Text(
                      'Your existing packages stay visible. Deactivate excess packages to free up space.'),
              ] else if (sub is ShopSubscription && plan is ShopPlan) ...[
                Text(
                    'Live general offers   ${sub.liveOffers} / ${plan.generalOffers ?? 'Unlimited'}'),
                Text(
                    'Coupon batches today   ${sub.dailyBatches} / ${plan.dailyBatches}'),
              ],
              Text(
                  'Operators   ${sub.activeOperators} active · ${sub.pendingOperators} invited · ${plan.operators} allowed'),
            ])));
  }

  Widget _plan(BuildContext context, BusinessSubscription<BusinessPlan> sub,
      BusinessPlan plan) {
    final theme = Theme.of(context);
    final green = theme.colorScheme.primary;
    final current = plan.code == sub.current.code;
    final recommended = plan.code == 'STARTER';
    final action = switch (plan.action) {
      'RENEW' => 'Renew',
      'UPGRADE' => 'Upgrade to',
      _ => 'Choose'
    };
    Widget feature(String title, {bool included = true}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(included ? Icons.check_circle_outline : Icons.lock_outline,
              size: 19, color: included ? green : null),
          const SizedBox(width: 8),
          Expanded(child: Text(title)),
        ]));
    return Card(
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(
                width: recommended ? 2 : 1,
                color: recommended ? green : theme.colorScheme.outlineVariant)),
        child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(plan.name,
                            style: theme.textTheme.titleLarge
                                ?.copyWith(fontWeight: FontWeight.bold)),
                        if (recommended)
                          DecoratedBox(
                              decoration: BoxDecoration(
                                  color: green,
                                  borderRadius: BorderRadius.circular(24)),
                              child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 4),
                                  child: Text('Recommended',
                                      style: theme.textTheme.labelMedium
                                          ?.copyWith(
                                              color: theme
                                                  .colorScheme.onPrimary)))),
                      ]),
                  const SizedBox(height: 8),
                  Text(
                      '${businessPrice(plan.pricePaise)} · ${plan.days == 0 ? 'No expiry' : '${plan.days} days'}',
                      style: theme.textTheme.titleMedium?.copyWith(
                          color: green, fontWeight: FontWeight.bold)),
                  if (current)
                    Text('Current plan',
                        style:
                            theme.textTheme.labelLarge?.copyWith(color: green)),
                  const Divider(height: 24),
                  if (plan is ServicePlan) ...[
                    feature('Business listing & owner login'),
                    feature('${plan.packages} service packages'),
                    feature('${plan.photos} business photos'),
                    feature(plan.operators == 0
                        ? 'Owner only'
                        : '${plan.operators} additional operators'),
                    feature('Offline calendar management',
                        included: plan.offlineCalendar),
                    feature('Online calendar management',
                        included: plan.onlineCalendar),
                  ] else if (plan is ShopPlan) ...[
                    feature('Business listing, photos & gallery'),
                    feature(
                        '${plan.generalOffers ?? 'Unlimited'} live general offer${plan.generalOffers == 1 ? '' : 's'}'),
                    feature(
                        plan.dailyBatches == 0
                            ? 'Coupon batches locked'
                            : '${plan.dailyBatches} batch${plan.dailyBatches == 1 ? '' : 'es'} per day · ${plan.couponsPerBatch} coupons each',
                        included: plan.dailyBatches > 0),
                    feature('Repeat yesterday’s setup',
                        included: plan.repeatYesterday),
                    feature(plan.operators == 0
                        ? 'Owner only'
                        : '${plan.operators} additional operator${plan.operators == 1 ? '' : 's'}'),
                    feature(plan.canManageCoupons
                        ? 'Coupon history, redemption & cancellation'
                        : 'Read-only coupon history'),
                    feature('Operator-wise summary',
                        included: plan.operatorSummary),
                  ],
                  if (plan.purchasable &&
                      widget.business.status == 'VERIFIED') ...[
                    const SizedBox(height: 10),
                    if (plan.action == 'UPGRADE')
                      Text(_terms(sub, plan), style: theme.textTheme.bodySmall),
                    FilledButton(
                        onPressed:
                            _busy ? null : () => _checkout(sub, plan, action),
                        child: Text(
                            '$action ${plan.name} · ${businessPrice(plan.amountPaise!)}',
                            textAlign: TextAlign.center)),
                  ],
                ])));
  }
}
