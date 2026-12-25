import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/business_repository.dart';
import '../../shared/models/business.dart';
import '../events/makeup_calendar_screen.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../../shared/widgets/module_route.dart';
import '../hall_owner/hall_operator_workspace.dart';
import 'operator_schedule_screen.dart';

typedef _Grant = Map<String, dynamic>;

// The business schedule and an individually assigned hall expose different
// resources. Never convert a hall grant into business-wide access.
Map<String?, _Grant> _schedules(Iterable<_Grant> grants, String id) {
  final result = <String?, _Grant>{};
  for (final grant in grants) {
    if (grant['businessId'] != id ||
        grant['status'] != 'ACTIVE' ||
        grant['verified'] != true) {
      continue;
    }
    if (grant['role'] == 'HALL_OPERATOR') {
      final hall = grant['hallId'];
      if (hall is String && hall.isNotEmpty) result[hall] = grant;
    } else if (grant['canViewSchedule'] == true ||
        grant['canManageSchedule'] == true) {
      result[null] = grant;
    }
  }
  return result;
}

/// Returns null when this business has no delegated calendar or bookings.
Widget? operatorDestination(List<Map<String, dynamic>> grants,
    {required bool bookings}) {
  final id = grants.firstOrNull?['businessId'];
  if (id is! String || id.isEmpty) return null;
  final scopes = _schedules(grants, id).keys.toSet();
  if (scopes.isEmpty) return null;
  return AccessGuard(
    scope: 'business',
    child: _OperatorDestination(id, scopes, bookings),
  );
}

class _OperatorDestination extends ConsumerWidget {
  const _OperatorDestination(this.businessId, this.scopes, this.bookings);

  final String businessId;
  final Set<String?> scopes;
  final bool bookings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Reconcile open pages as well as the picker on revocation or role change.
    return ref.watch(myOperatorAccessProvider).when(
          loading: () =>
              const Scaffold(body: Center(child: CircularProgressIndicator())),
          error: (error, _) => Scaffold(
            appBar: AppBar(),
            body: GxNetworkError(
              error: error,
              title: 'Could not check operator access',
              onRetry: () => ref.invalidate(myOperatorAccessProvider),
            ),
          ),
          data: (rows) {
            final available = _schedules(rows, businessId)
              ..removeWhere((scope, _) => !scopes.contains(scope));
            if (available.isEmpty) {
              return Scaffold(
                appBar: AppBar(),
                body: const Center(child: Text('Operator access unavailable')),
              );
            }
            final name = available.values.first['businessName'] as String;
            if (scopes.length == 1) {
              final hall = scopes.single;
              final grant = available[hall]!;
              if (hall == null && grant['canManageSchedule'] == true &&
                  (grant['eventServices'] as List? ?? []).contains('MAKEUP')) {
                return MakeupCalendarScreen(
                  business: Business(
                    id: businessId,
                    name: name,
                    type: 'SERVICE',
                    status: 'VERIFIED',
                    ownerId: '',
                    eventServices: const ['MAKEUP'],
                  ),
                  isOperator: true,
                  initialTab: bookings ? 1 : 0,
                );
              }
              return hall == null
                  ? OperatorScheduleScreen(
                      businessId: businessId,
                      businessName: name,
                      canManage: grant['canManageSchedule'] == true,
                      bookingsOnly: bookings,
                    )
                  : HallOperatorWorkspace(
                      businessId: businessId,
                      businessName: name,
                      hallId: hall,
                      hallName: grant['hallName'] as String? ?? 'Assigned hall',
                      bookingsOnly: bookings,
                    );
            }
            return BusinessWorkspace(
              builder: (context) => Scaffold(
                appBar: AppBar(title: Text(bookings ? 'Bookings' : 'Calendar')),
                body: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    BusinessSectionHeading(
                      icon: Icons.storefront_outlined,
                      title: name,
                      subtitle: 'Choose an assignment',
                    ),
                    for (final scope in available.keys)
                      ListTile(
                        title: Text(scope == null
                            ? 'Business schedule'
                            : available[scope]!['hallName'] as String? ??
                                'Assigned hall'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.push<void>(
                            context,
                            ModuleRoute.business(
                                builder: (_) => _OperatorDestination(
                                    businessId, {scope}, bookings))),
                      ),
                  ],
                ),
              ),
            );
          },
        );
  }
}
