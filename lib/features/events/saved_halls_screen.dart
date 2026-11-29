import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/widgets/gx_empty.dart';
import '../../shared/widgets/gx_network_error.dart';
import 'hall_bookmark.dart';
import 'hall_customer_flow_screen.dart';

class SavedHallsScreen extends ConsumerWidget {
  const SavedHallsScreen({
    super.key,
    required this.eventType,
    required this.date,
    required this.guests,
    required this.acPreference,
  });

  final String eventType;
  final DateTime date;
  final int guests;
  final String acPreference;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(title: const Text('Saved halls')),
      body: ref.watch(savedHallsProvider).when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, _) => GxNetworkError(
              error: error,
              title: 'Could not load saved halls',
              onRetry: () => ref.invalidate(savedHallsProvider),
            ),
            data: (halls) => RefreshIndicator(
              onRefresh: () => ref.refresh(savedHallsProvider.future),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(12),
                children: [
                  if (halls.isEmpty)
                    const GxEmptyState(
                      icon: Icons.favorite_border,
                      title: 'No saved halls yet',
                      message: 'Tap the heart on a hall to find it here later.',
                    ),
                  for (final hall in halls) _hallTile(context, hall),
                ],
              ),
            ),
          ),
    );
  }

  Widget _hallTile(BuildContext context, Map<String, dynamic> hall) {
    final public = hall['available'] == true;
    final city = hall['cityId'] as String?;
    final today = DateUtils.dateOnly(DateTime.now());
    return Card(
      child: ListTile(
        leading: const Icon(Icons.meeting_room_outlined),
        title: Text(public ? '${hall['hallName']}' : 'Hall unavailable'),
        subtitle: Text(public
            ? [hall['businessName'], hall['location']]
                .whereType<String>()
                .join(' · ')
            : 'This hall is currently off the marketplace.'),
        trailing: HallBookmarkButton(hallId: hall['hallId'] as String),
        onTap: !public || city == null
            ? null
            : () => Navigator.push<void>(
                  context,
                  MaterialPageRoute(
                      builder: (_) => HallCustomerProfileScreen(
                            hall: hall,
                            cityId: city,
                            eventType: eventType,
                            date: date.isBefore(today) ? today : date,
                            guests: guests,
                            acPreference: acPreference,
                          )),
                ),
      ),
    );
  }
}
