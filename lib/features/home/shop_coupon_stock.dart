import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../theme.dart';
import 'shop_discovery.dart';

// One clock for all visible batches. Only the timestamp repaints each second.
final couponResetClockProvider = StreamProvider.autoDispose((ref) =>
    Stream.periodic(const Duration(seconds: 1), (_) => untilShopMidnight()));

class _ResetLabel extends ConsumerWidget {
  const _ResetLabel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final remaining =
        ref.watch(couponResetClockProvider).value ?? untilShopMidnight();
    final h = remaining.inHours;
    final m = remaining.inMinutes.remainder(60);
    final s = remaining.inSeconds.remainder(60).toString().padLeft(2, '0');
    return Text("Resets in ${h > 0 ? '${h}h ' : ''}${m}m ${s}s",
        style: TextStyle(fontSize: 11, color: context.gxMutedInk));
  }
}

/// The customer ticket and final confirmation use the same stock snapshot.
class CouponStock extends StatelessWidget {
  const CouponStock({super.key, required this.offer});

  final Map<String, dynamic> offer;

  @override
  Widget build(BuildContext context) {
    final total = offer['total'] as int? ?? 0;
    if (total <= 0) return const Text('No batch today');
    final left = (offer['available'] as int? ?? 0).clamp(0, total);
    final ratio = left / total;
    final (ink, alert) = switch (left) {
      0 => (Theme.of(context).colorScheme.error, 'Sold out today'),
      _ when left <= 3 || ratio <= .15 => (
          context.gxWarningInk,
          'Almost gone — only a few left today.'
        ),
      _ when left <= 8 || ratio <= .35 => (
          context.gxWarningInk,
          'Going fast — limited coupons left.'
        ),
      _ => (context.gxSuccessInk, ''),
    };
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: ink.withValues(alpha: .06),
        border: Border.all(color: ink.withValues(alpha: .18)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(alignment: WrapAlignment.spaceBetween, spacing: 8, children: [
          Text('●  Available today',
              style: TextStyle(
                  fontSize: 11, fontWeight: FontWeight.w600, color: ink)),
          const _ResetLabel(),
        ]),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('$left',
                style: TextStyle(
                    fontSize: 27, fontWeight: FontWeight.w700, color: ink)),
            Text('left out of $total today',
                style: TextStyle(color: context.gxMutedInk, fontSize: 12)),
          ],
        ),
        const SizedBox(height: 6),
        LinearProgressIndicator(
          value: ratio,
          minHeight: 7,
          borderRadius: BorderRadius.circular(8),
          backgroundColor: context.gx.border,
          color: context.gxSuccessInk,
          semanticsLabel: 'Coupons remaining',
        ),
        const SizedBox(height: 8),
        Text('$left of $total coupons remaining',
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        if (alert.isNotEmpty)
          Text(alert, style: TextStyle(fontSize: 12, color: ink)),
      ]),
    );
  }
}
