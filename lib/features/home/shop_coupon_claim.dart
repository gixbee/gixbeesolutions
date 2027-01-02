part of 'shop_coupons.dart';

/// The full claim screen and the existing deal sheet share the same checkout.
class DailyCouponClaim extends ConsumerStatefulWidget {
  const DailyCouponClaim(
      {super.key, required this.offer, this.embedded = false});
  final Map<String, dynamic> offer;
  final bool embedded;

  @override
  ConsumerState<DailyCouponClaim> createState() => _DailyCouponClaimState();
}

class _DailyCouponClaimState extends ConsumerState<DailyCouponClaim> {
  _Row? _claim;
  _Row? _available;
  int? _balance;
  String? _error;
  bool _busy = false;
  bool _success = false;
  Razorpay? _gateway;
  String? _orderId;

  String get _id => widget.offer['id'];

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _gateway?.clear();
    super.dispose();
  }

  bool _blocksClaim(_Row row) =>
      row['offerId'] == _id ||
      (row['businessId'] != null &&
          row['businessId'] == widget.offer['businessId'] &&
          row['serviceDate'] == shopTodayIst() &&
          (row['status'] == 'ACTIVE' || row['status'] == 'REDEEMED'));

  Future<void> _refresh({String? notice}) async {
    setState(() {
      _busy = true;
      _error = notice;
    });
    final repo = ref.read(businessRepositoryProvider);
    try {
      final (balance, claims) = await (
        repo.shopCoinBalance(),
        repo.shopOfferClaims(),
      ).wait;
      if (!mounted) return;
      final issued = claims.where(_blocksClaim).firstOrNull;
      // Paused or sold-out inventory must not hide an already-issued pass.
      final available = issued == null
          ? (await repo.shopOffers(offerId: _id))
              .where((row) =>
                  row['id'] == _id &&
                  row['claimMode'] == 'CLAIM' &&
                  row['paused'] != true &&
                  row['available'] != 0)
              .firstOrNull
          : null;
      _claim = issued;
      _available = available;
      _balance = balance;
    } catch (_) {
      _balance = null;
      _error = notice ?? 'Could not load your coupon or shop coins. Try again.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _paid(PaymentSuccessResponse response) async {
    if (!mounted) return;
    String? notice;
    try {
      final order = response.orderId;
      final payment = response.paymentId;
      if (order == null || order != _orderId || payment == null) {
        throw StateError('Missing payment reference');
      }
      final status = await ref
          .read(matchingRepositoryProvider)
          .verifyPayment(order, payment);
      if (status != 'CREDITED') notice = paymentStateMessage(status);
    } catch (_) {
      notice =
          'Check Pending payments to confirm this purchase before paying again.';
    }
    if (!mounted) return;
    ref.invalidate(shopCoinsProvider);
    await _refresh(notice: notice);
  }

  Future<void> _buyCoins() async {
    if (_busy) return;
    // Recheck inventory and pending credits before starting a new checkout.
    await _refresh();
    if (!mounted ||
        _available == null ||
        _claim != null ||
        (_balance ?? 2) >= 2) {
      return;
    }
    setState(() => _busy = true);
    try {
      final order =
          await ref.read(businessRepositoryProvider).createShopCoinOrder();
      if (!mounted) return;
      _orderId = order['orderId'] as String?;
      if (_orderId == null ||
          order['amount'] != 200 ||
          order['currency'] != 'INR' ||
          order['keyId'] == null) {
        throw StateError('The shop coin checkout changed.');
      }
      _gateway ??= Razorpay()
        ..on(Razorpay.EVENT_PAYMENT_SUCCESS, _paid)
        ..on(Razorpay.EVENT_PAYMENT_ERROR, (PaymentFailureResponse _) {
          if (mounted) {
            _refresh(notice: 'Payment interrupted. Check Pending payments.');
          }
        })
        ..on(Razorpay.EVENT_EXTERNAL_WALLET, (_) {
          if (mounted) {
            _refresh(
                notice: 'Check Pending payments to confirm this purchase.');
          }
        });
      _gateway!.open({
        'key': order['keyId'],
        'order_id': _orderId,
        'amount': order['amount'],
        'currency': 'INR',
        'name': 'Gixbee',
        'description': '2 shop coupon coins',
      });
    } catch (_) {
      if (mounted) {
        await _refresh(
            notice:
                'Could not open checkout. Check Pending payments before trying again.');
      }
    }
  }

  Future<void> _confirm() async {
    if (_busy || _claim != null || _available == null || (_balance ?? 0) < 2) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result =
          await ref.read(businessRepositoryProvider).claimShopOffer(_id);
      if (!mounted) return;
      if (result['offerId'] != _id ||
          result['id'] == null ||
          result['code'] == null) {
        throw StateError('Incomplete claim response');
      }
      setState(() {
        _claim = result;
        _success = isActiveCoupon(result);
        _busy = false;
      });
      refreshShopCustomer(ref);
    } catch (error) {
      if (!mounted) return;
      final body = error is DioException ? error.response?.data : null;
      // A lost response can still mean a completed claim. Recover it by ID.
      refreshShopCustomer(ref);
      await _refresh(
          notice: body is Map && body['message'] is String
              ? body['message'] as String
              : 'Could not confirm this claim. Check My coupons before trying again.');
    }
  }

  Future<void> _pending() async {
    await Navigator.push(context,
        MaterialPageRoute(builder: (_) => const PendingPaymentsScreen()));
    if (!mounted) return;
    ref.invalidate(shopCoinsProvider);
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final embedded = widget.embedded;
    final balance = _balance;
    // Keep the confirmation in sync with inventory changes in other sessions.
    final discovery = embedded ? null : ref.watch(shopDiscoveryProvider).value;
    final live = discovery?.shops
        .expand((s) => s.batches)
        .where((batch) => batch['id'] == _id)
        .firstOrNull;
    final offer = {...widget.offer, ...?_available, ...?live};
    final available = _available != null &&
        offer['paused'] != true &&
        offer['available'] != 0 &&
        (discovery == null || live != null);
    final issued = _claim;
    if (issued != null && !embedded) {
      return _IssuedCoupon(claim: issued, success: _success);
    }
    final buy = available && balance != null && balance < 2;
    final action = GxButton(
      loading: _busy,
      label: !available || balance == null
          ? 'Refresh'
          : buy
              ? 'Buy 2 shop coins · ₹2'
              : embedded
                  ? 'Claim for 2 shop coins'
                  : 'Confirm & claim · 2 coins',
      onTap: !available || balance == null
          ? () => _refresh()
          : buy
              ? _buyCoins
              : _confirm,
    );
    final body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          if (embedded) ...[
            Text(offer.shop, textAlign: TextAlign.center, style: _title),
            Text(offer.title, textAlign: TextAlign.center),
            if (offer.benefit case final String benefit)
              Text(benefit, textAlign: TextAlign.center, style: _bold),
            if (offer['description'] case final String description)
              Text(description, textAlign: TextAlign.center),
          ] else ...[
            _detail(Icons.storefront_outlined, offer.shop, bold: true),
            const Text(
                'You are claiming today’s daily coupon. Walk-in offers are free.'),
            CouponTicket(
                offer: offer, showStock: available && offer['total'] != null),
          ],
          if (_error != null)
            Text(_error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          if (issued != null) ...[
            if (issued['status'] == 'ACTIVE')
              _Code(issued)
            else
              Text(
                  switch (issued['status']) {
                    'REDEEMED' => 'Coupon redeemed',
                    'CANCELLED' => issued['coinsRefunded'] == 2
                        ? 'Coupon cancelled · 2 shop coins refunded'
                        : 'Coupon cancelled',
                    _ => 'Coupon expired',
                  },
                  textAlign: TextAlign.center),
            GxButton(label: 'Done', onTap: () => Navigator.pop(context)),
          ] else ...[
            if (!available && balance != null)
              const Text(
                  'This coupon is no longer available. Your unused coins stay in your balance.')
            else if (balance != null) ...[
              _panel(
                  context,
                  [
                    const Text('Claim summary', style: _bold),
                    _coinRow('Available coins', '$balance'),
                    _coinRow('Coupon claim', '−2 coins'),
                    const Divider(),
                    _coinRow('Balance after claim',
                        '${buy ? 0 : balance - 2} coins'),
                    Text(
                        'Refunded if staff cancels at the billing counter before midnight IST. Unused expired coupons are not refunded.',
                        style:
                            TextStyle(color: context.gxMutedInk, fontSize: 13)),
                  ],
                  color: context.gx.card2),
              if (buy)
                const Text(
                    'Buying coins does not reserve a coupon. If it sells out, your coins remain available for other shop coupons.'),
            ],
            if (embedded) action,
            TextButton(
                onPressed: _busy ? null : _pending,
                child: const Text('Pending payments')),
          ],
        ]);
    if (embedded) return body;
    return Scaffold(
      appBar: AppBar(title: const Text('Confirm claim')),
      body:
          SafeArea(child: SingleChildScrollView(padding: _inset, child: body)),
      bottomNavigationBar: SafeArea(top: false, minimum: _inset, child: action),
    );
  }

  Widget _coinRow(String label, String value) => Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: 8,
        children: [Text(label), Text(value, style: _bold)],
      );
}

class _IssuedCoupon extends ConsumerWidget {
  const _IssuedCoupon({required this.claim, required this.success});
  final _Row claim;
  final bool success;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = ref.watch(customerCouponsProvider).value;
    final current =
        rows?.where((c) => c['id'] == claim['id']).firstOrNull ?? claim;
    final active = isActiveCoupon(current);
    return Scaffold(
      appBar: AppBar(title: Text(active ? 'Coupon claimed' : 'Coupon details')),
      body: SafeArea(
          child: ListView(padding: _inset, children: [
        if (active && success) ...[
          Icon(Icons.check_circle_rounded,
              color: context.gxSuccessInk, size: 72),
          const Text('Coupon claimed!',
              textAlign: TextAlign.center, style: _title),
          const Text('2 coins used · your pass is ready',
              textAlign: TextAlign.center),
        ] else ...[
          if (active)
            const Text('You already have a coupon for this business today.',
                style: _bold),
          Text(current.hint, textAlign: TextAlign.center),
        ],
        const SizedBox(height: 16),
        _panel(
            context,
            [
              Text(current.shop, style: _bold),
              Text(current.title, style: _title),
              if (active)
                _Code(current)
              else
                Align(
                    alignment: Alignment.centerLeft,
                    child: _status(context, current)),
              if (active)
                const Text('Valid until midnight IST.',
                    textAlign: TextAlign.center),
            ],
            border: context.gxSuccessInk.withValues(alpha: .48)),
        const SizedBox(height: 16),
        GxButton(
            label: 'Open coupon pass',
            onTap: () =>
                _push(context, CouponPassScreen(claimId: current['id']))),
        const SizedBox(height: 10),
        GxButton(
            label: 'My coupons',
            filled: false,
            onTap: () => _push(context, const MyCouponsScreen())),
        TextButton(
            onPressed: () => backToNearbyOffers(context),
            child: const Text('Back to offers')),
      ])),
    );
  }
}
