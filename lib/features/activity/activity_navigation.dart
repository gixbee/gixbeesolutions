import '../../shared/widgets/module_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/booking_repository.dart';
import '../../repositories/business_repository.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../hall_owner/hall_access.dart';
import '../business/hiring_requests_screen.dart';
import '../events/event_plan_detail_screen.dart';
import '../jobs/find_job_module.dart';
import '../jobs/booking_detail_screen.dart';
import '../jobs/my_bookings_screen.dart';
import '../rentals/my_rentals_screen.dart';
import '../rentals/owner_rentals_screen.dart';

/// Opens the established detail flow for an activity feed row.
/// Returns `true` when the user may have changed the underlying record.
Future<bool> openActivityDetail(
  BuildContext context,
  WidgetRef ref,
  Map<String, dynamic> item,
) async {
  final detail = item['detail'];
  if (detail is! Map) return false;
  final kind = detail['kind']?.toString() ?? '';
  final id = detail['id']?.toString() ?? item['id']?.toString() ?? '';
  final extra = detail['extra'] is Map
      ? Map<String, dynamic>.from(detail['extra'] as Map)
      : <String, dynamic>{};

  switch (kind) {
    case 'booking':
      if (extra['asWorker'] is bool && !allowModuleAccess(
          context, ref, extra['asWorker'] == true ? 'earn_hourly' : 'instant_help')) {
        return false;
      }
      final booking =
          await ref.read(bookingRepositoryProvider).getBookingById(id);
      if (booking == null || !context.mounted) return false;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => BookingDetailScreen(booking: booking),
        ),
      );
      ref.invalidate(myBookingsProvider);
      return true;
    case 'rental_reservation':
      final asOwner = extra['asOwner'] == true;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => asOwner
              ? AccessGuard(
                  scope: 'business',
                  child: OwnerRentalsScreen(
                    businessId: extra['businessId']?.toString(),
                    initialReservationId: id,
                  ),
                )
              : MyRentalsScreen(initialReservationId: id),
        ),
      );
      return true;
    case 'event_plan':
    case 'event_quote':
      final planId =
          (kind == 'event_quote' ? extra['planId'] : id)?.toString() ?? id;
      final bid = extra['businessId']?.toString();
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => bid == null || bid.isEmpty
              ? EventPlanDetailScreen(planId: planId)
              : AccessGuard(
                  scope: 'business',
                  child: _VendorEvent(planId: planId, businessId: bid)),
        ),
      );
      return true;
    case 'job_application':
      await Navigator.push(
        context,
        ModuleRoute.findJob(
          builder: (_) => FindJobModule(initialIndex: 1, focusApplicationId: id),
        ),
      );
      return true;
    case 'hiring_request':
      await Navigator.push(
        context,
        ModuleRoute.hireService(
          builder: (_) => HiringRequestDetailScreen(requestId: id),
        ),
      );
      return true;
    default:
      return false;
  }
}

/// A saved feed row can predate rejection or an ownership transfer.
class _VendorEvent extends ConsumerWidget {
  const _VendorEvent({required this.planId, required this.businessId});

  final String planId;
  final String businessId;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      ref.watch(myBusinessesProvider).when(
            loading: () => const Scaffold(
                body: Center(child: CircularProgressIndicator())),
            error: (error, _) => Scaffold(
              appBar: AppBar(),
              body: GxNetworkError(
                  error: error,
                  onRetry: () => ref.invalidate(myBusinessesProvider)),
            ),
            data: (items) {
              final current = items.where((b) => b.id == businessId).firstOrNull;
              if (current == null) {
                return Scaffold(
                  appBar: AppBar(),
                  body: const Center(
                      child: Text('This business is no longer on your account.')),
                );
              }
              return HallAccessScreen.guard(current,
                  EventPlanDetailScreen(planId: planId, business: current));
            },
          );
}

/// Legacy service booking tabs (Upcoming / Active / Past).
Future<void> openServiceBookingsLegacy(BuildContext context) {
  return Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => const MyBookingsScreen()),
  );
}
