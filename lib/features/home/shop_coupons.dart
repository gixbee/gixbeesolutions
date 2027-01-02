import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';

import '../../repositories/business_repository.dart';
import '../../repositories/matching_repository.dart';
import '../../shared/widgets/gx_button.dart';
import '../../theme.dart';
import '../jobs/pending_payments_screen.dart';
import 'shop_coupon_stock.dart';
import 'shop_discovery.dart';
import 'todays_offers_screen.dart' show backToNearbyOffers;

part 'shop_coupon_claim.dart';

typedef _Row = Map<String, dynamic>;

const _title = TextStyle(fontSize: 19, fontWeight: FontWeight.w700);
const _bold = TextStyle(fontWeight: FontWeight.w700);
const _inset = EdgeInsets.all(16);

extension on _Row {
  String get shop => this['businessName'] ?? 'Gixbee partner';
  String get title => this['offerTitle'] ?? this['title'] ?? 'Daily coupon';
  String? get benefit => this['offerSummary'] ?? this['discount'];
  String get date {
    final day = DateTime.tryParse(this['serviceDate'] ?? '');
    return day == null ? 'today' : DateFormat('d MMM yyyy').format(day);
  }

  String get status => isActiveCoupon(this)
      ? 'Ready to redeem'
      : switch (this['status']) {
          'REDEEMED' => 'Redeemed',
          'CANCELLED' => 'Cancelled',
          _ => 'Expired',
        };

  String get hint {
    if (isActiveCoupon(this)) return 'Show this screen at the billing counter.';
    if (this['status'] == 'REDEEMED') return 'Offer applied successfully.';
    if (this['status'] != 'CANCELLED') {
      return 'Unused coupons expire without a refund.';
    }
    final reason = switch (this['cancelReason']) {
      'product_not_liked' => 'Product not liked.',
      'size_stock_unavailable' => 'Size or stock unavailable.',
      _ => 'Cancelled at the billing counter.',
    };
    final refunded = this['coinsRefunded'] as int? ?? 0;
    return refunded > 0 ? '$reason $refunded shop coins refunded.' : reason;
  }
}

Widget _panel(BuildContext context, List<Widget> children,
        {Color? color, Color? border}) =>
    Material(
      color: color ?? context.gx.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: border ?? context.gx.border),
      ),
      child: Padding(
        padding: _inset,
        child: Column(
          spacing: 8,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );

Widget _detail(IconData icon, String text, {Color? color, bool bold = false}) =>
    Row(spacing: 8, children: [
      Icon(icon, size: 18, color: color),
      Expanded(
          child: Text(text,
              style: TextStyle(
                  color: color, fontWeight: bold ? FontWeight.w700 : null))),
    ]);

class _Code extends StatelessWidget {
  const _Code(this.coupon);
  final _Row coupon;

  @override
  Widget build(BuildContext context) {
    final active = isActiveCoupon(coupon);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('Your GX code', textAlign: TextAlign.center, style: _bold),
      Container(
        margin: const EdgeInsets.symmetric(vertical: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: active ? context.gxSuccessSurface : context.gx.card2,
          borderRadius: BorderRadius.circular(12),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: SelectableText(coupon['code'],
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 36,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 2,
                  color: active ? context.gxSuccessInk : context.gxMutedInk)),
        ),
      ),
      Text(
          active
              ? 'Show this code at billing before payment'
              : 'Coupon reference · no longer active',
          textAlign: TextAlign.center,
          style: TextStyle(color: context.gxMutedInk, fontSize: 13)),
    ]);
  }
}

/// Both the shop's live batch and the customer's issued snapshot use this ticket.
class CouponTicket extends StatelessWidget {
  const CouponTicket(
      {super.key,
      required this.offer,
      this.preview = false,
      this.showStock = false});
  final Map<String, dynamic> offer;
  final bool preview;
  final bool showStock;

  @override
  Widget build(BuildContext context) {
    final active = offer['status'] == 'ACTIVE' && isActiveCoupon(offer);
    final green = context.gxSuccessInk;
    return _panel(
        context,
        [
          if (offer['code'] != null && offer['status'] != null) ...[
            _Code(offer),
            const Divider(),
          ],
          _detail(Icons.confirmation_number_outlined, 'Daily coupon',
              color: green, bold: true),
          Text(offer.title, style: _title),
          if (offer.benefit case final String benefit when benefit.isNotEmpty)
            Text(benefit,
                style: TextStyle(
                    fontSize: 17, fontWeight: FontWeight.w700, color: green)),
          Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              color: context.gxIsLight
                  ? const Color(0xfffff5d4)
                  : context.gx.card2,
            ),
            child: _detail(Icons.schedule_rounded,
                'Valid ${offer.date} · until midnight IST',
                color: context.gxWarningInk),
          ),
          if (offer['exclusionNote'] case final String exclusions
              when exclusions.isNotEmpty)
            Text('Exclusions: $exclusions',
                style: TextStyle(color: context.gxMutedInk)),
          if (showStock) CouponStock(offer: offer),
          if (active) ...[
            const Divider(),
            const Text('How to redeem this coupon', style: _bold),
            _detail(Icons.check_circle, 'Claimed on Gixbee', color: green),
            _detail(
                Icons.storefront_outlined, 'Visit today before midnight IST.'),
            _detail(Icons.confirmation_number_outlined,
                'Show your GX code before payment.'),
            _detail(Icons.receipt_long_outlined,
                'Staff applies the offer and confirms redemption. Refresh this pass to check.'),
          ] else if (preview)
            const ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text('How to redeem', style: _bold),
              children: [
                Text(
                    'Claim using 2 coins, visit before midnight IST and show your GX code before payment. Staff will apply the offer.')
              ],
            ),
        ],
        color: active
            ? Color.alphaBlend(green.withValues(alpha: .04), context.gx.card)
            : null,
        border: green.withValues(alpha: .48));
  }
}

Widget _status(BuildContext context, _Row coupon) {
  final color = switch (coupon.status) {
    'Cancelled' => Theme.of(context).colorScheme.error,
    'Expired' => context.gxMutedInk,
    _ => context.gxSuccessInk,
  };
  return Container(
    padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 10),
    decoration: BoxDecoration(
        color: color.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(24)),
    child: Text(coupon.status,
        style:
            TextStyle(fontWeight: FontWeight.w600, color: color, fontSize: 12)),
  );
}

void _push(BuildContext context, Widget page) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

void _reload(WidgetRef ref) {
  ref.invalidate(customerCouponsProvider);
  ref.invalidate(shopCoinsProvider);
}

Widget _retry(WidgetRef ref) => Center(
      child: TextButton.icon(
        onPressed: () => _reload(ref),
        icon: const Icon(Icons.refresh),
        label: const Text('Could not load coupons. Retry'),
      ),
    );

class MyCouponsScreen extends ConsumerStatefulWidget {
  const MyCouponsScreen({super.key});
  @override
  ConsumerState<MyCouponsScreen> createState() => _MyCouponsScreenState();
}

class _MyCouponsScreenState extends ConsumerState<MyCouponsScreen> {
  String filter = 'All';

  @override
  Widget build(BuildContext context) {
    final coins = ref.watch(shopCoinsProvider);
    final claims = ref.watch(customerCouponsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('My coupons'), actions: [
        IconButton(
            tooltip: 'Refresh',
            onPressed: claims.isLoading ? null : () => _reload(ref),
            icon: const Icon(Icons.refresh_rounded)),
      ]),
      body: SafeArea(
          child: claims.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, __) => _retry(ref),
        data: (rows) {
          final active = rows.where(isActiveCoupon).toList();
          final past = rows.where((row) => !isActiveCoupon(row)).toList();
          final groups = {'All': rows, 'Active': active, 'History': past};
          return ListView(padding: _inset, children: [
            _panel(
                context,
                [
                  _detail(Icons.confirmation_number_outlined, 'Your coupons',
                      color: context.gxSuccessInk, bold: true),
                  Text(
                      '${active.length} active · ${coins.value == null ? 'Balance unavailable' : '${coins.value} coins available'}'),
                ],
                color: context.gxSuccessSurface),
            const SizedBox(height: 12),
            Wrap(spacing: 6, children: [
              for (final entry in groups.entries)
                ChoiceChip(
                  showCheckmark: false,
                  label: Text('${entry.key} (${entry.value.length})'),
                  selected: filter == entry.key,
                  selectedColor: GixbeeTheme.greenAction,
                  labelStyle: TextStyle(
                      color:
                          filter == entry.key ? Colors.white : context.gx.ink),
                  onSelected: (_) => setState(() => filter = entry.key),
                ),
            ]),
            if (filter != 'History' && active.isNotEmpty)
              ..._section('Redeem today', active),
            if (filter != 'Active' && past.isNotEmpty)
              ..._section('History', past),
            if (groups[filter]!.isEmpty)
              Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: _panel(context, [
                    Icon(Icons.confirmation_number_outlined,
                        size: 36, color: context.gxSuccessInk),
                    Text(
                        switch (filter) {
                          'Active' => 'No active coupons yet.',
                          'History' => 'No past coupons yet.',
                          _ => 'No coupons yet.',
                        },
                        textAlign: TextAlign.center),
                    GxButton(
                        label: 'Explore offers',
                        filled: false,
                        onTap: () => backToNearbyOffers(context)),
                  ])),
          ]);
        },
      )),
    );
  }

  List<Widget> _section(String label, List<_Row> items) => [
        Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(label, style: _bold)),
        for (final coupon in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: InkWell(
              onTap: () =>
                  _push(context, CouponPassScreen(claimId: coupon['id'])),
              borderRadius: BorderRadius.circular(16),
              child: _panel(context, [
                Row(children: [
                  Expanded(child: Text(coupon.shop, style: _bold)),
                  const Icon(Icons.chevron_right_rounded),
                ]),
                Wrap(
                    spacing: 10,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [_status(context, coupon), Text(coupon.date)]),
                Text(coupon['code'],
                    style: _bold.copyWith(color: context.gxSuccessInk)),
                _panel(
                    context,
                    [
                      Text(coupon.title, style: _bold),
                      if (coupon.benefit case final String benefit)
                        Text(benefit),
                    ],
                    color: context.gxSuccessSurface),
              ]),
            ),
          ),
      ];
}

class CouponPassScreen extends ConsumerStatefulWidget {
  const CouponPassScreen({super.key, required this.claimId});
  final String claimId;
  @override
  ConsumerState<CouponPassScreen> createState() => _CouponPassScreenState();
}

class _CouponPassScreenState extends ConsumerState<CouponPassScreen> {
  @override
  void initState() {
    super.initState();
    // A counter may have already redeemed a coupon visible in the cached list.
    if (ref.read(customerCouponsProvider).hasValue) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reload(ref);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final claims = ref.watch(customerCouponsProvider);
    final coupon =
        claims.value?.where((c) => c['id'] == widget.claimId).firstOrNull;
    final active = coupon != null && isActiveCoupon(coupon);
    return Scaffold(
      appBar:
          AppBar(title: Text(active ? 'Show at counter' : 'Coupon details')),
      body: SafeArea(
          child: claims.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, __) => _retry(ref),
        data: (_) {
          if (coupon == null) {
            return const Center(child: Text('Coupon not found.'));
          }
          final resolved = DateTime.tryParse(coupon['resolvedAt'] ??
              coupon['redeemedAt'] ??
              coupon['cancelledAt'] ??
              '');
          return ListView(padding: _inset, children: [
            _detail(Icons.storefront_outlined, coupon.shop, bold: true),
            const SizedBox(height: 12),
            CouponTicket(offer: coupon),
            const SizedBox(height: 12),
            _panel(context, [
              const Text('Coupon status', style: _bold),
              Align(
                  alignment: Alignment.centerLeft,
                  child: _status(context, coupon)),
              if (active) const _TimeLeft(),
              Text(coupon.hint),
              if (!active && resolved != null)
                Text(
                    'Updated ${DateFormat('d MMM, h:mm a').format(resolved.toUtc().add(const Duration(hours: 5, minutes: 30)))} IST'),
            ]),
            const SizedBox(height: 12),
            _panel(context, [
              Text(coupon.shop, style: _bold),
              if (coupon['location'] case final String address
                  when address.isNotEmpty)
                _detail(Icons.location_on_outlined, address),
              _detail(Icons.schedule_rounded,
                  coupon['openingHours'] ?? 'Hours on request'),
              if (coupon['phone'] case final String phone when phone.isNotEmpty)
                _detail(Icons.phone_outlined, phone),
            ]),
          ]);
        },
      )),
      bottomNavigationBar: SafeArea(
          top: false,
          minimum: _inset,
          child: GxButton(
              label: 'Refresh status',
              filled: false,
              loading: claims.isLoading,
              onTap: () => _reload(ref))),
    );
  }
}

class _TimeLeft extends ConsumerWidget {
  const _TimeLeft();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final duration =
        ref.watch(couponResetClockProvider).value ?? untilShopMidnight();
    final clock = duration.toString().split('.').first;
    return _detail(Icons.schedule_rounded, '$clock left until midnight IST',
        color: context.gxWarningInk);
  }
}
