import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../repositories/hall_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/widgets/gx_network_error.dart';
import 'hall_access.dart';
import 'hall_business_home_screen.dart';
import 'hall_setup_screen.dart';

final _venueReadyProvider = FutureProvider.autoDispose
    .family<Map<String, dynamic>, String>((ref, businessId) async {
  return ref.watch(hallRepositoryProvider).getVenue(businessId);
});

/// Even the first venue lookup can initialize settings. Check access first.
class HallEntry extends HallAccessScreen {
  const HallEntry({super.key, required super.business});

  @override
  Widget buildVerified(Business current) => Consumer(
        builder: (context, ref, _) {
          final ready = _venueReadyProvider(current.id);
          return ref.watch(ready).when(
                loading: () => const Scaffold(
                    body: Center(child: CircularProgressIndicator())),
                error: (error, _) => Scaffold(
                  appBar: AppBar(title: const Text('Hall management')),
                  body: GxNetworkError(
                    title: 'Could not open halls',
                    error: error,
                    onRetry: () => ref.invalidate(ready),
                  ),
                ),
                data: (venue) => venue['hallSetupComplete'] == true
                    ? HallBusinessHomeScreen(
                        business: current, initialVenue: venue)
                    : HallSetupScreen(business: current),
              );
        },
      );
}
