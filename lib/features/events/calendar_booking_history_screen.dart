import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/events_repository.dart';
import '../../shared/widgets/gx_network_error.dart';

class CalendarBookingHistoryScreen extends ConsumerStatefulWidget {
  const CalendarBookingHistoryScreen({
    super.key,
    required this.businessId,
    required this.entryId,
    required this.title,
  });

  final String businessId;
  final String entryId;
  final String title;

  @override
  ConsumerState<CalendarBookingHistoryScreen> createState() =>
      _CalendarBookingHistoryScreenState();
}

class _CalendarBookingHistoryScreenState
    extends ConsumerState<CalendarBookingHistoryScreen> {
  late Future<List<Map<String, dynamic>>> _history = _load();

  Future<List<Map<String, dynamic>>> _load() => ref
      .read(eventsRepositoryProvider)
      .calendarBookingHistory(widget.businessId, widget.entryId);

  String _value(String key, Object? value) => value == null
      ? '—'
      : key == 'title'
          ? '$value'
          : eventDate(value);

  Widget _change(Map<String, dynamic> entry) {
    final previous = entry['previous'] as Map?;
    final current = entry['current'] as Map;
    final previousDetails = previous?['details'] as Map?;
    final details = current['details'] as Map?;
    final action = switch (entry['action']) {
      'CREATED' => 'Created',
      'UPDATED' => 'Updated',
      'CANCELLED' => 'Released',
      _ => 'Changed',
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('$action · ${entry['actorName'] ?? 'Team member'}',
                style: Theme.of(context).textTheme.titleMedium),
            Text(eventDate(entry['createdAt'])),
            for (final (key, label) in const [
              ('title', 'Title'),
              ('startAt', 'Starts'),
              ('endAt', 'Ends'),
            ])
              if (previous?[key] != current[key])
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(previous == null
                      ? '$label · ${_value(key, current[key])}'
                      : '$label · ${_value(key, previous[key])} → ${_value(key, current[key])}'),
                ),
            if (details?['service'] == 'MAKEUP')
              for (final (key, label) in const [
                ('client', 'Client'),
                ('phone', 'Phone'),
                ('event', 'Event'),
                ('operatorName', 'Operator'),
                ('source', 'Source'),
                ('notes', 'Notes'),
              ])
                if (previousDetails?[key] != details?[key] &&
                    (previousDetails != null || details?[key] != ''))
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(previousDetails == null
                        ? '$label · ${details?[key]}'
                        : '$label · ${previousDetails[key]} → ${details?[key]}'),
                  ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Change history')),
        body: FutureBuilder<List<Map<String, dynamic>>>(
          future: _history,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return GxNetworkError(
                error: snapshot.error,
                title: 'Could not load change history',
                onRetry: () => setState(() {
                  _history = _load();
                }),
              );
            }
            final history = snapshot.data ?? const [];
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(widget.title,
                    style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 12),
                if (history.isEmpty)
                  const Text('No changes have been recorded for this booking.'),
                for (final change in history) _change(change),
              ],
            );
          },
        ),
      );
}
