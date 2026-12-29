import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/business_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/module_route.dart';
import '../../theme.dart';
import '../business/business_operators_screen.dart';
import '../business/service_subscription_screen.dart';
import '../business/event_business_settings_screen.dart';
import 'event_plans_screen.dart';
import 'event_service_catalogue_screen.dart';
import 'photography_owner_calendar_screen.dart';
import 'service_areas_flow_screen.dart';

/// Uses the same business, permissions and booking register as the listing.
class DecorationDashboard extends ConsumerWidget {
  const DecorationDashboard({super.key, required this.business});

  final Business business;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final businesses = ref.watch(myBusinessesProvider).asData?.value;
    final listed = businesses?.where((b) => b.id == business.id).firstOrNull;
    final current = listed ?? business;
    return BusinessWorkspace(builder: (context) {
      final green = businessAccent(context);
      final theme = Theme.of(context).textTheme;
      Future<void> open(Widget page) async {
        await Navigator.push<void>(
            context, ModuleRoute.business(builder: (_) => page));
        if (context.mounted) ref.invalidate(myBusinessesProvider);
      }

      Widget action(IconData icon, Color tone, String title, Widget page,
              {int count = 0}) =>
          Card(
            clipBehavior: Clip.antiAlias,
            margin: EdgeInsets.zero,
            child: InkWell(
              onTap: () => open(page),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 16),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Badge.count(
                    count: count,
                    isLabelVisible: count > 0,
                    child: CircleAvatar(
                      radius: 24,
                      backgroundColor: tone.withValues(alpha: .12),
                      child: Icon(icon,
                          color: Theme.of(context).brightness == Brightness.dark
                              ? Color.lerp(tone, Colors.white, .45)
                              : tone),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(title,
                      textAlign: TextAlign.center,
                      style: theme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700)),
                ]),
              ),
            ),
          );

      final verified = (businesses == null || listed != null) &&
          current.status == 'VERIFIED' &&
          (current.serviceType == 'DECORATION' ||
              current.eventServices.contains('DECORATION'));
      return Scaffold(
        appBar: AppBar(title: const Text('Decoration dashboard')),
        body: SafeArea(
            child: ListView(padding: const EdgeInsets.all(16), children: [
          Card(
            color: context.gx.card2,
            margin: const EdgeInsets.only(bottom: 18),
            child: ListTile(
              contentPadding: const EdgeInsets.all(16),
              leading: Icon(Icons.storefront_outlined, size: 32, color: green),
              title: Text(current.name,
                  style: theme.titleLarge
                      ?.copyWith(fontWeight: FontWeight.w800, color: green)),
              subtitle: Text([
                if (verified) 'Decoration · Verified',
                if (current.address?.trim().isNotEmpty == true)
                  current.address!,
                if (current.phone?.trim().isNotEmpty == true) current.phone!,
              ].join('\n')),
              trailing: verified ? const Icon(Icons.edit_outlined) : null,
              onTap: verified
                  ? () => open(EventBusinessSettingsScreen(business: current))
                  : null,
            ),
          ),
          if (!verified)
            const Text(
                'A verified decoration business is required to manage listings.')
          else ...[
            Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  leading: Icon(Icons.map_outlined, color: green),
                  title: const Text('Service areas'),
                  subtitle:
                      const Text('Choose the states and districts you serve.'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => open(ServiceAreasFlowScreen(
                      business: current, service: 'DECORATION')),
                )),
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text('Quick actions',
                    style: theme.titleMedium
                        ?.copyWith(color: green, fontWeight: FontWeight.w800))),
            LayoutBuilder(builder: (context, constraints) {
              final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
              final columns = constraints.maxWidth >= 360 * scale ? 3 : 2;
              final tiles = [
                action(
                    Icons.inventory_2_outlined,
                    Colors.pink.shade700,
                    'Packages & Services',
                    EventServiceCatalogueScreen(
                        business: current, service: 'DECORATION')),
                action(
                    Icons.calendar_month_outlined,
                    Colors.blue.shade800,
                    'Calendar',
                    ServiceCalendarGate(business: current,
                        child: PhotographyOwnerCalendarScreen(
                          business: current, service: 'DECORATION'))),
                action(
                    Icons.photo_library_outlined,
                    Colors.indigo.shade600,
                    'Photos & Gallery',
                    EventServiceCatalogueScreen(
                        business: current,
                        service: 'DECORATION',
                        galleryOnly: true)),
                action(Icons.inbox_outlined, Colors.deepOrange.shade700,
                    'Booking Requests', EventPlansScreen(business: current),
                    count: current.pendingActionCount),
                action(Icons.group_outlined, Colors.teal.shade700, 'Operators',
                    BusinessOperatorsScreen(business: current)),
                action(Icons.workspace_premium_outlined, Colors.green.shade800,
                    'Service plans', ServiceSubscriptionScreen(business: current)),
                action(
                    Icons.receipt_long_outlined,
                    Colors.blueGrey.shade700,
                    'Booking register',
                    EventPlansScreen(business: current, bookingsOnly: true)),
              ];
              return Column(spacing: 10, children: [
                for (var start = 0; start < tiles.length; start += columns)
                  IntrinsicHeight(
                      child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 10,
                    children: [
                      for (final tile in tiles.skip(start).take(columns))
                        Expanded(child: tile),
                    ],
                  )),
              ]);
            }),
          ],
        ])),
      );
    });
  }
}
