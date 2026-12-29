import '../../shared/widgets/module_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/business_repository.dart';
import '../../repositories/events_repository.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../events/event_vendor_calendar_screen.dart';

final _scheduleProvider = FutureProvider.autoDispose
    .family<Map<String, dynamic>, String>((ref, businessId) {
      ref.watch(serviceCalendarRevisionProvider(businessId));
      return ref.watch(businessRepositoryProvider).operatorSchedule(businessId);
    });

class OperatorScheduleScreen extends ConsumerStatefulWidget {
  const OperatorScheduleScreen({
    super.key,
    required this.businessId,
    required this.businessName,
    this.canManage = false,
    this.bookingsOnly = false,
  });

  final String businessId;
  final String businessName;
  final bool canManage;
  final bool bookingsOnly;

  @override
  ConsumerState<OperatorScheduleScreen> createState() =>
      _OperatorScheduleScreenState();
}

class _OperatorScheduleScreenState
    extends ConsumerState<OperatorScheduleScreen> {
  bool _busy = false;

  void _refresh() => ref.invalidate(_scheduleProvider(widget.businessId));

  Future<void> _changeDay(DateTime day, {required bool blocked}) async {
    if (_busy || !widget.canManage) return;
    setState(() => _busy = true);
    try {
      final repository = ref.read(businessRepositoryProvider);
      if (blocked) {
        await repository.addOfflineDay(widget.businessId, day);
      } else {
        await repository.removeOfflineDay(widget.businessId, day);
      }
    } catch (error) {
      if (mounted) {
        showGxSnack(context, eventError(error), type: GxSnackType.error);
      }
    } finally {
      // Access may have changed while the calendar was open.
      if (mounted) {
        setState(() => _busy = false);
        _refresh();
      }
    }
  }

  Future<void> _blockDay() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final day = await showDatePicker(
      context: context,
      initialDate: today,
      firstDate: today,
      lastDate: today.add(const Duration(days: 730)),
    );
    if (day != null && mounted) await _changeDay(day, blocked: true);
  }

  @override
  Widget build(BuildContext context) {
    final schedule = ref.watch(_scheduleProvider(widget.businessId));
    return BusinessWorkspace(
        builder: (context) => _buildWorkspace(context, schedule));
  }

  Widget _buildWorkspace(
          BuildContext context, AsyncValue<Map<String, dynamic>> result) =>
      Scaffold(
        appBar: AppBar(
          title: Text(widget.businessName),
          actions: [
            IconButton(
              tooltip: 'Refresh schedule',
              onPressed: _busy || result.isLoading ? null : _refresh,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: result.when(
          skipLoadingOnRefresh: false,
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => GxNetworkError(
            error: error,
            title: 'Schedule unavailable',
            onRetry: _refresh,
          ),
          data: (schedule) {
            final canManage = widget.canManage &&
                !widget.bookingsOnly &&
                schedule['canManageSchedule'] == true;
            final bookings = (schedule['bookings'] as List).cast<Map>();
            final offlineDays = (schedule['offlineDays'] as List)
                .map((value) => DateTime.tryParse('$value'))
                .whereType<DateTime>()
                .where(
                    (day) => !day.isBefore(DateUtils.dateOnly(DateTime.now())));
            final removable = canManage
                ? (schedule['releasableDays'] as List).toSet()
                : const <String>{};
            final dates = MaterialLocalizations.of(context);
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (!widget.bookingsOnly) ...[
                  Text('Calendar',
                      style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 8),
                  if (!canManage)
                    const Text('View only')
                  else
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton(
                            onPressed: _busy ? null : _blockDay,
                            child: const Text('Block a day')),
                        if (schedule['outsideBookings'] == true)
                          OutlinedButton(
                            onPressed: _busy
                                ? null
                                : () async {
                                    await Navigator.push<void>(
                                      context,
                                      ModuleRoute.business(
                                          builder: (_) =>
                                              EventVendorCalendarScreen(
                                                  businessId:
                                                      widget.businessId)),
                                    );
                                    if (mounted) _refresh();
                                  },
                            child: const Text('Outside bookings'),
                          ),
                      ],
                    ),
                  for (final day in offlineDays)
                    ListTile(
                      leading: const Icon(Icons.event_busy_outlined),
                      title: Text(dates.formatFullDate(day)),
                      subtitle: const Text('Unavailable'),
                      trailing: removable
                              .contains(day.toIso8601String().substring(0, 10))
                          ? TextButton(
                              onPressed: _busy
                                  ? null
                                  : () => _changeDay(day, blocked: false),
                              child: const Text('Release'),
                            )
                          : null,
                    ),
                  const Divider(),
                ],
                Text('Gixbee bookings',
                    style: Theme.of(context).textTheme.titleLarge),
                if (bookings.isEmpty)
                  const ListTile(
                      title: Text('No bookings for this business yet')),
                for (final booking in bookings)
                  ListTile(
                    title: Text('${booking['title'] ?? 'Event'}'),
                    subtitle: Text([
                      '${eventDate(booking['startAt'])} – ${eventDate(booking['endAt'])}',
                      if (booking['hallName'] != null) '${booking['hallName']}',
                      if (booking['guestCount'] != null)
                        '${booking['guestCount']} guests',
                      if (booking['location'] != null) '${booking['location']}',
                      switch (booking['status']) {
                        'COMPLETED' => 'Completed',
                        'CANCEL_REQUESTED' => 'Cancellation requested',
                        _ => 'Confirmed',
                      },
                    ].join(' · ')),
                  ),
              ],
            );
          },
        ),
      );
}
