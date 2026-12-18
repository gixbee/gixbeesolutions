import '../../shared/widgets/module_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/business_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_empty.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../../theme.dart';
import '../business/hiring_listing.dart' show hiringReviewNote;
import '../business/list_business_details_screen.dart';
import '../business/list_business_type_screen.dart';

extension HallListing on Business {
  bool get offersHall =>
      type == 'SERVICE' &&
      (serviceType == 'HALL' || eventServices.contains('HALL'));
}

/// Mount the operational widget (including its initState) only after checking
/// the signed-in account's own listings. Route arguments identify a listing,
/// but cannot grant access or override its current review status.
abstract class HallAccessScreen extends ConsumerWidget {
  const HallAccessScreen({super.key, required this.business});

  final Business business;

  /// Shared event pages can also be opened from a mixed hall listing.
  static Widget guard(Business? business, Widget page) =>
      business == null
          ? page
          : AccessGuard(
              scope: 'business',
              child: business.offersHall && page is! HallAccessScreen
                  ? _HallOwnerPage(business: business, child: page)
                  : page,
            );

  // Only the assigned calendar and read-only inbox opt into staff access.
  String? get operatorHallId => null;

  @protected
  Widget buildVerified(Business current);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(userAccessProvider.select((s) => s.allows('business')))) {
      return const RestrictedAccessScreen(scope: 'business');
    }
    final assignedHall = operatorHallId;
    void refresh() {
      if (assignedHall == null) {
        ref.invalidate(myBusinessesProvider);
      } else {
        ref.invalidate(myOperatorAccessProvider);
      }
    }

    Widget statusPage(Widget content) => BusinessWorkspace(
          builder: (context) => Scaffold(
            appBar: AppBar(title: const Text('Business verification')),
            body: SafeArea(
              child: ListView(
                  padding: const EdgeInsets.all(16), children: [content]),
            ),
          ),
        );
    Widget unavailable() => statusPage(const GxEmptyState(
          icon: Icons.lock_outline,
          title: 'Hall access unavailable',
          message: 'This hall is not available to your account.',
        ));
    Widget failed(Object error, StackTrace _) => statusPage(GxNetworkError(
          title: 'Could not check hall access',
          error: error,
          onRetry: refresh,
        ));
    Widget loading() =>
        const Scaffold(body: Center(child: CircularProgressIndicator()));

    if (assignedHall != null) {
      return ref.watch(myOperatorAccessProvider).when(
            loading: loading,
            error: failed,
            data: (rows) {
              final allowed = rows.any((row) =>
                  row['role'] == 'HALL_OPERATOR' &&
                  row['status'] == 'ACTIVE' &&
                  row['verified'] == true &&
                  row['businessId'] == business.id &&
                  row['hallId'] == assignedHall);
              return allowed ? buildVerified(business) : unavailable();
            },
          );
    }
    return ref.watch(myBusinessesProvider).when(
          loading: loading,
          error: failed,
          data: (list) {
            final current = list
                .where((b) => b.id == business.id && b.offersHall)
                .firstOrNull;
            if (current == null) return unavailable();
            if (current.status == 'VERIFIED') return buildVerified(current);
            return statusPage(Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                Text(current.name,
                    style: Theme.of(context).textTheme.titleLarge),
                HallVerificationNotice(business: current),
                TextButton.icon(
                  icon: const Icon(Icons.refresh),
                  label: const Text('Refresh status'),
                  onPressed: refresh,
                ),
              ],
            ));
          },
        );
  }
}

class _HallOwnerPage extends HallAccessScreen {
  const _HallOwnerPage({required super.business, required this.child});
  final Widget child;

  @override
  Widget buildVerified(Business current) => child;
}

class HallVerificationNotice extends StatelessWidget {
  const HallVerificationNotice({super.key, required this.business});
  final Business business;

  @override
  Widget build(BuildContext context) {
    final correction =
        const {'REJECTED', 'NEEDS_CHANGES'}.contains(business.status);
    final note = hiringReviewNote(business.hiringProfile);
    final (heading, icon) = switch (business.status) {
      'REJECTED' => ('Business Verification Rejected', Icons.cancel_outlined),
      'NEEDS_CHANGES' => (
          'Business Verification Needs Changes',
          Icons.edit_note
        ),
      _ => ('Business Verification Pending', Icons.schedule_rounded),
    };
    final color = business.status == 'REJECTED'
        ? Theme.of(context).colorScheme.error
        : context.gxWarningInk;
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withValues(alpha: 0.2)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  Icon(icon, size: 21, color: color),
                  Expanded(
                      child: Text(heading,
                          style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: color))),
                ]),
            if (correction)
              Text(note.isNotEmpty
                  ? note
                  : 'No review note was provided. Please check your registration details.'),
            Text(
              'Manage, Calendar and Requests will unlock automatically once your business is verified.',
              style: TextStyle(color: context.gx.ink, height: 1.35),
            ),
            if (correction)
              FilledButton.icon(
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Update & Resubmit',
                    textAlign: TextAlign.center),
                onPressed: () => Navigator.of(context).push<void>(
                  ModuleRoute.business(
                      builder: (_) => ListBusinessDetailsScreen(
                          type: BusinessType.service, existing: business)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
