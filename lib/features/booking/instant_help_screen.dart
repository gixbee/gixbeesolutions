import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../theme.dart';
import '../../services/location_service.dart';
import '../../repositories/auth_repository.dart';
import '../../repositories/worker_repository.dart'; // nearbyCountsProvider
import '../../shared/widgets/dribbble_background.dart';
import '../../shared/widgets/gx_pressable.dart';
import '../../shared/widgets/gx_action_grid.dart';
import '../../shared/widgets/gx_skeleton.dart';
import '../jobs/pro_skill_provider.dart';
import '../jobs/pro_skill_taxonomy.dart';
import 'instant_request_screen.dart';
import 'instant_help_unblock_screen.dart';

/// Uber/Grab-style Instant Help entry: the customer picks a SERVICE, never a
/// person. Tapping a trade goes straight to the request screen (issues +
/// address + budget) and the request is broadcast to all nearby live pros —
/// first to accept is assigned. Trades come from the PRO_TRADE master
/// (admin-managed), with the static taxonomy as offline fallback.
class InstantHelpScreen extends ConsumerWidget {
  const InstantHelpScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tradesAsync = ref.watch(proTradesProvider);
    final address = ref.watch(currentAddressProvider);
    final counts = ref.watch(nearbyCountsProvider);

    return Scaffold(
      backgroundColor: context.gx.bg,
      appBar: AppBar(
        title: const Text('Instant Help'),
        backgroundColor: context.gx.bg,
        foregroundColor: context.gx.ink,
      ),
      body: DribbbleBackground(
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
            children: [
              Text('What do you need help with?',
                  style: TextStyle(
                      fontSize: 23,
                      fontWeight: FontWeight.w900,
                      height: 1.2,
                      color: context.gx.ink)),
              const SizedBox(height: 8),
              Row(children: [
                Icon(Icons.location_on_outlined,
                    size: 17, color: context.gxAccentInk),
                const SizedBox(width: 5),
                Expanded(
                    child: Text(address,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 13, color: context.gxMutedInk))),
              ]),
              const SizedBox(height: 20),
              tradesAsync.when(
                loading: () => Column(children: [
                  Row(children: [
                    SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: context.gxAccentInk)),
                    const SizedBox(width: 10),
                    Expanded(
                        child: Text('Loading services…',
                            style: TextStyle(color: context.gxMutedInk))),
                  ]),
                  const SizedBox(height: 12),
                  GxActionGrid(
                      maxColumns: 4,
                      children: List.generate(
                          6,
                          (_) => const GxSkeleton(
                              width: double.infinity,
                              height: 120,
                              radius: 16))),
                ]),
                error: (_, __) => _grid(context, ref, kProTrades, counts),
                data: (trades) => _grid(
                    context, ref, trades.isEmpty ? kProTrades : trades, counts),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _grid(BuildContext context, WidgetRef ref, List<ProTrade> trades,
      AsyncValue<Map<String, int>> counts) {
    final checking = counts.isLoading && !counts.hasError;
    return GxActionGrid(
      maxColumns: 4,
      children: [
        for (final trade in trades)
          _trade(context, ref, trade, checking,
              checking || counts.hasError ? null : counts.value?[trade.name]),
      ],
    );
  }

  Widget _trade(BuildContext context, WidgetRef ref, ProTrade t, bool checking,
      int? count) {
    final live = count != null && count > 0;
    final availability = checking
        ? 'Checking availability…'
        : live
            ? '~$count live nearby'
            : count == 0
                ? 'No live pros nearby'
                : 'Availability unknown';
    return Semantics(
      button: true,
      child: GxPressable(
        onTap: () async {
          final user = ref.read(currentUserProvider).value;
          if (user?.instantHelpBlocked == true) {
            await openInstantHelpUnblockScreen(context);
            return;
          }
          if (!context.mounted) return;
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => InstantRequestScreen(
                skill: t.name,
                issueOptions: t.subSkills,
              ),
            ),
          );
        },
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: context.gx.card,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: context.gx.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: context.gxAccentInk.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(t.icon, color: context.gxAccentInk, size: 21),
              ),
              const SizedBox(height: 12),
              Text(t.name,
                  style: TextStyle(
                      fontSize: 15,
                      height: 1.2,
                      fontWeight: FontWeight.w800,
                      color: context.gx.ink)),
              const SizedBox(height: 4),
              Row(children: [
                if (live) ...[
                  Icon(Icons.circle, size: 7, color: context.gxSuccessInk),
                  const SizedBox(width: 5),
                ],
                Flexible(
                    child: Text(availability,
                        style: TextStyle(
                            fontSize: 12,
                            height: 1.3,
                            fontWeight:
                                live ? FontWeight.w700 : FontWeight.w500,
                            color: live
                                ? context.gxSuccessInk
                                : context.gxMutedInk))),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}
