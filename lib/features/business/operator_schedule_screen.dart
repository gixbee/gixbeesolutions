import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/business_repository.dart';
import '../../repositories/events_repository.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../events/event_vendor_calendar_screen.dart';

class OperatorScheduleScreen extends ConsumerStatefulWidget {
  const OperatorScheduleScreen({
    super.key,
    required this.businessId,
    required this.businessName,
  });

  final String businessId;
  final String businessName;

  @override
  ConsumerState<OperatorScheduleScreen> createState() =>
      _OperatorScheduleScreenState();
}

class _OperatorScheduleScreenState
    extends ConsumerState<OperatorScheduleScreen> {
  late Future<Map<String, dynamic>> _schedule = _load();
  bool _busy = false;

  Future<Map<String, dynamic>> _load() =>
      ref.read(businessRepositoryProvider).operatorSchedule(widget.businessId);

  Future<void> _changeDay(DateTime day, {required bool blocked}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final repository = ref.read(businessRepositoryProvider);
      if (blocked) {
        await repository.addOfflineDay(widget.businessId, day);
      } else {
        await repository.removeOfflineDay(widget.businessId, day);
      }
      if (mounted) setState(() => _schedule = _load());
    } catch (error) {
      if (mounted) {
        showGxSnack(context, eventError(error), type: GxSnackType.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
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
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(widget.businessName),
          actions: [
            IconButton(
              tooltip: 'Refresh schedule',
              onPressed:
                  _busy ? null : () => setState(() => _schedule = _load()),
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: FutureBuilder<Map<String, dynamic>>(
          future: _schedule,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return GxNetworkError(
                error: snapshot.error,
                title: 'Schedule unavailable',
                onRetry: () => setState(() => _schedule = _load()),
              );
            }
            final schedule = snapshot.data!;
            final bookings = (schedule['bookings'] as List).cast<Map>();
            final offlineDays = (schedule['offlineDays'] as List)
                .map((value) => DateTime.tryParse('$value'))
                .whereType<DateTime>()
                .where(
                    (day) => !day.isBefore(DateUtils.dateOnly(DateTime.now())));
            final removable = (schedule['releasableDays'] as List).toSet();
            final dates = MaterialLocalizations.of(context);
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text('Calendar', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton(
                        onPressed: _busy ? null : _blockDay,
                        child: const Text('Block a day')),
                    if (schedule['outsideBookings'] == true)
                      OutlinedButton(
                        onPressed: () => Navigator.push<void>(
                          context,
                          MaterialPageRoute(
                              builder: (_) => EventVendorCalendarScreen(
                                  businessId: widget.businessId)),
                        ),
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
