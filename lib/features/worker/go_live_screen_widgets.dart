import 'package:flutter/material.dart';

import '../../shared/widgets/gx_button.dart';
import '../../theme.dart';

class GoLiveJobCreditsCard extends StatelessWidget {
  const GoLiveJobCreditsCard({
    super.key,
    required this.balance,
    required this.onBuyPack,
  });

  final int balance;
  final VoidCallback onBuyPack;

  @override
  Widget build(BuildContext context) {
    final isLow = balance == 0;
    final color = isLow ? GixbeeTheme.accentGold : GixbeeTheme.accentGreen;
    return Container(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        border: Border.all(color: color.withValues(alpha: 0.35), width: 1.5),
        borderRadius: BorderRadius.circular(14),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      margin: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isLow ? Icons.lock_clock : Icons.confirmation_num_outlined,
                size: 18,
                color: color,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  isLow ? 'No job credits remaining' : 'Job Credits: $balance',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: color.withValues(alpha: 0.9),
                  ),
                ),
              ),
              if (isLow)
                GxButton(
                  label: 'Buy Pack',
                  expand: false,
                  height: 36,
                  fontSize: 13,
                  onTap: onBuyPack,
                ),
            ],
          ),
          if (isLow) ...[
            const SizedBox(height: 6),
            const Text(
              'You need job credits to accept new bookings. Buy a pack now.',
              style: TextStyle(fontSize: 12, height: 1.3),
            ),
          ],
        ],
      ),
    );
  }
}

class GoLiveStatCard extends StatelessWidget {
  const GoLiveStatCard({
    super.key,
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        color: context.gx.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.gx.border),
      ),
      alignment: Alignment.center,
      child: Column(
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w900,
              color: context.gx.ink,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: context.gx.ink.withValues(alpha: 0.55),
            ),
          ),
        ],
      ),
    );
  }
}

class GoLiveVerificationBadge extends StatelessWidget {
  const GoLiveVerificationBadge({super.key, required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    switch (status) {
      case 'VERIFIED':
        return Row(children: [
          const Icon(Icons.verified_user,
              size: 12, color: GixbeeTheme.accentGreen),
          const SizedBox(width: 5),
          Flexible(
              child: Text('Profile approved',
                  style: TextStyle(
                      fontSize: 12,
                      color: context.gx.ink.withValues(alpha: 0.55)))),
        ]);
      case 'REJECTED':
        final error = Theme.of(context).colorScheme.error;
        return Row(children: [
          Icon(Icons.cancel, size: 12, color: error),
          const SizedBox(width: 5),
          Flexible(
              child: Text('Verification Rejected',
                  style: TextStyle(
                      fontSize: 12,
                      color: error,
                      fontWeight: FontWeight.w600))),
        ]);
      default:
        return const Row(children: [
          Icon(Icons.access_time, size: 12, color: GixbeeTheme.accentGold),
          SizedBox(width: 5),
          Flexible(
              child: Text('Verification Pending',
                  style: TextStyle(
                      fontSize: 12,
                      color: GixbeeTheme.accentGold,
                      fontWeight: FontWeight.w600))),
        ]);
    }
  }
}
