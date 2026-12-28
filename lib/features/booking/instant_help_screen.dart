import '../../shared/widgets/module_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../theme.dart';
import '../../services/journey_tracker.dart';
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

/// Customers choose an active trade and then the skills needed for the job.
class InstantHelpScreen extends ConsumerStatefulWidget {
  const InstantHelpScreen({
    super.key,
    this.tradeHints = const [],
    this.suggestedRate = 0,
    this.serviceRates = const {},
  });

  final List<String> tradeHints;
  final double suggestedRate;
  final Map<String, double> serviceRates;

  @override
  ConsumerState<InstantHelpScreen> createState() => _InstantHelpScreenState();
}

class _InstantHelpScreenState extends ConsumerState<InstantHelpScreen> {
  @override
  void initState() {
    super.initState();
    ref.read(journeyTrackerProvider).track('instant_help', 'entered');
  }

  // Older profiles may use "Trade: skill". A free-form title must never
  // become an unrecognised booking category or a partial trade match.
  ProTrade? _profileTrade(List<ProTrade> trades) {
    for (final hint in widget.tradeHints) {
      final key = hint.split(':').first.trim().toLowerCase();
      for (final trade in trades) {
        if (trade.name.toLowerCase() == key ||
            trade.displayName.toLowerCase() == key) {
          return trade;
        }
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(proTradesProvider, (_, trades) {
      if (!trades.hasValue && trades.hasError && !trades.isLoading) {
        ref
            .read(journeyTrackerProvider)
            .track('instant_help', 'entered', failed: true);
      }
    });
    final tradesAsync = ref.watch(proTradesProvider);
    if (widget.tradeHints.isNotEmpty &&
        ref.watch(currentUserProvider).value?.instantHelpBlocked != true) {
      final trade = _profileTrade(tradesAsync.value ?? const []);
      if (trade != null) {
        return InstantRequestScreen(
          key: ValueKey(trade.name),
          skill: trade.name,
          suggestedRate: widget.serviceRates[trade.name] ?? widget.suggestedRate,
        );
      }
    }
    final address = ref.watch(currentAddressProvider);
    final counts = ref.watch(nearbyCountsProvider);

    return Scaffold(
      backgroundColor: context.gx.bg,
      appBar: AppBar(
        title: const Text('Instant Help'),
        backgroundColor: context.gx.bg,
        foregroundColor: context.gx.ink,
        actions: [
          IconButton(
            tooltip: 'Refresh services',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: tradesAsync.isLoading
                ? null
                : () {
                    ref.invalidate(subSkillsProvider);
                    ref.invalidate(proTradesProvider);
                    ref.invalidate(nearbyCountsProvider);
                  },
          ),
        ],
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
                error: (_, __) => Column(children: [
                  Text('Could not load services.',
                      style: TextStyle(color: context.gxMutedInk)),
                  TextButton(
                      onPressed: () => ref.invalidate(proTradesProvider),
                      child: const Text('Retry')),
                ]),
                data: (trades) => trades.isEmpty
                    ? Text('No services are available right now.',
                        style: TextStyle(color: context.gxMutedInk))
                    : _grid(context, ref, trades, counts),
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
            ModuleRoute.instantHelp(
              builder: (_) => InstantRequestScreen(skill: t.name),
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
              Text(t.displayName,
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
