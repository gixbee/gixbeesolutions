import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/hall_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/widgets/gx_network_error.dart';
import 'hall_access.dart';
import 'hall_setup_screen.dart';

final _settings = FutureProvider.autoDispose.family((ref, String id) async {
  final repo = ref.watch(hallRepositoryProvider);
  final (venue, halls) = await (repo.getVenue(id), repo.listHalls(id)).wait;
  return (venue: venue, count: halls.length);
});

class HallVenueSettingsScreen extends HallAccessScreen {
  const HallVenueSettingsScreen({super.key, required super.business});
  @override
  Widget buildVerified(Business current) =>
      Consumer(builder: (context, ref, _) {
        final provider = _settings(current.id);
        return ref.watch(provider).when(
              data: (s) => HallVenueForm(
                  business: current, venue: s.venue, hallCount: s.count),
              loading: () => const Scaffold(
                  body: Center(child: CircularProgressIndicator())),
              error: (e, _) => Scaffold(
                  appBar: AppBar(title: const Text('Venue settings')),
                  body: GxNetworkError(
                      title: 'Could not open venue settings',
                      error: e,
                      onRetry: () => ref.invalidate(provider))),
            );
      });
}
