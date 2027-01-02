import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../repositories/hall_repository.dart';
import '../../shared/widgets/business_workspace.dart';

const hallIndiaOffset = Duration(hours: 5, minutes: 30);

DateTime hallCivilDay(DateTime utc, Duration offset) {
  final local = utc.toUtc().add(offset);
  return DateTime(local.year, local.month, local.day);
}

DateTime hallMidnight(DateTime day, Duration offset) =>
    DateTime.utc(day.year, day.month, day.day).subtract(offset);

String hallClock(DateTime instant, Duration offset) =>
    DateFormat('h:mm a').format(instant.toUtc().add(offset));

String hallRupees(num value) =>
    NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0)
        .format(value);

String hallLabel(Map row) {
  final name = (row['name'] as String?)?.trim();
  return name == null || name.isEmpty
      ? 'Hall ${row['hallNumber'] ?? ''}'.trim()
      : name;
}

typedef HallRow = Map<String, dynamic>;

enum HallSlotState {
  available('Available', Color(0xff117747)),
  held('Awaiting advance', Color(0xff975200)),
  confirmed('Confirmed', Color(0xffb42b35)),
  offline('Offline booking', Color(0xff4d44ae)),
  blocked('Blocked', Color(0xff86510a)),
  past('Past', Color(0xff68726d));

  const HallSlotState(this.label, this.color);
  final String label;
  final Color color;
}

class HallSlot {
  const HallSlot(this.offer, this.start, this.end, this.state, this.record);
  final HallRow offer;
  final DateTime start;
  final DateTime end;
  final HallSlotState state;
  final HallRow? record;

  String get id => offer['id'] as String;
  String get label => (offer['label'] ?? id).toString();
  String times(Duration offset) =>
      '${hallClock(start, offset)} – ${hallClock(end, offset)}';
}

/// The calendar endpoint supplies the current package and active intervals
/// in one response. Use half-open UTC intervals even on a non-Indian device.
class HallAvailability {
  HallAvailability(HallRow response)
      : offset = switch (response['venueTimezone']) {
          null || 'Asia/Kolkata' || 'Asia/Calcutta' => hallIndiaOffset,
          _ => Duration.zero,
        },
        package = (response['package'] as Map?) ?? const {},
        blocks = _records(response['blocks'])
            .where((b) => b['releasedAt'] == null)
            .toList(),
        reservations = _records(response['reservations']);

  final Duration offset;
  final Map package;
  final List<HallRow> blocks;
  final List<HallRow> reservations;

  static List<HallRow> _records(dynamic rows) =>
      (rows as List? ?? []).whereType<Map>().map(HallRow.from).toList();

  late final _offers = _records(package['slotOffers'])
      .where((o) => o['enabled'] != false && o['id'] is String)
      .toList();

  static Future<HallAvailability> load(
      HallRepository repo, String businessId, String hallId, DateTime day,
      {bool month = false}) async {
    final first = month ? DateTime(day.year, day.month) : day;
    final after = month
        ? DateTime(day.year, day.month + 1)
        : DateTime(day.year, day.month, day.day + 1);
    Future<HallAvailability> fetch(Duration offset) async =>
        HallAvailability(await repo.getCalendar(businessId, hallId,
            from: hallMidnight(first, offset),
            to: hallMidnight(after, offset)));
    final response = await fetch(hallIndiaOffset);
    if (response.offset != hallIndiaOffset) return fetch(response.offset);
    return response;
  }

  static int? _minutes(dynamic raw) {
    final parts = raw?.toString().split(':');
    if (parts == null || parts.length != 2) return null;
    final hour = int.tryParse(parts.first);
    final minute = int.tryParse(parts.last);
    if (hour == null ||
        minute == null ||
        hour < 0 ||
        hour > 23 ||
        minute < 0 ||
        minute > 59) {
      return null;
    }
    return hour * 60 + minute;
  }

  // A single month can have many days, slots and halls. Parse each occupied
  // interval once, then reuse it for the overview and the individual day.
  late final _intervals = {
    for (final row in [...blocks, ...reservations])
      row: (
        start: DateTime.tryParse('${row['startAt']}'),
        end: DateTime.tryParse('${row['endAt']}'),
        expiry: DateTime.tryParse('${row['expiresAt']}'),
      ),
  };

  bool overlaps(HallRow row, DateTime start, DateTime end) {
    final range = _intervals[row];
    return range?.start?.isBefore(end) == true &&
        range?.end?.isAfter(start) == true;
  }

  Iterable<HallSlot> slots(DateTime day, DateTime now,
      {String? editing, bool overview = false}) sync* {
    final midnight = hallMidnight(day, offset);
    for (final offer in _offers) {
      final from = _minutes(offer['hallFrom']);
      final to = _minutes(offer['hallTo']);
      if (from == null || to == null || from >= to) continue;
      final start = midnight.add(Duration(minutes: from));
      final end = midnight.add(Duration(minutes: to));
      final booking = reservations
          .where((r) =>
              overlaps(r, start, end) &&
              (r['status'] == 'CONFIRMED' ||
                  r['status'] == 'HELD' &&
                      (_intervals[r]?.expiry?.isAfter(now) ?? true)))
          .firstOrNull;
      final block = blocks
          .where((r) =>
              (editing == null || r['offlineBookingId'] != editing) &&
              overlaps(r, start, end))
          .firstOrNull;
      final state = booking != null
          ? booking['status'] == 'HELD'
              ? HallSlotState.held
              : HallSlotState.confirmed
          : block != null
              ? block['offlineBookingId'] == null
                  ? HallSlotState.blocked
                  : HallSlotState.offline
              : (overview ? start : end).isAfter(now)
                  ? HallSlotState.available
                  : HallSlotState.past;
      yield HallSlot(offer, start, end, state, booking ?? block);
    }
  }
}

class HallPanel extends StatelessWidget {
  const HallPanel({super.key, required this.children, this.tint = false});
  final List<Widget> children;
  final bool tint;
  @override
  Widget build(BuildContext context) => Card(
      margin: EdgeInsets.zero,
      color: tint ? Theme.of(context).colorScheme.primaryContainer : null,
      child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: children)));
}

class HallCalendarPage extends StatelessWidget {
  const HallCalendarPage(
      {super.key,
      required this.title,
      required this.body,
      this.actions = const [],
      this.footer});
  final String title;
  final Widget body;
  final List<Widget> actions;
  final Widget? footer;
  @override
  Widget build(BuildContext context) => BusinessWorkspace(builder: (context) {
        Widget bounded(Widget child) => Align(
            alignment: Alignment.topCenter,
            heightFactor: 1,
            child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: child));
        return Scaffold(
          appBar: AppBar(
            backgroundColor: businessActionGreen,
            foregroundColor: Colors.white,
            title: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(title,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 19,
                        fontWeight: FontWeight.w800))),
            actions: actions,
          ),
          body: SafeArea(bottom: footer == null, child: bounded(body)),
          bottomNavigationBar: footer == null
              ? null
              : Material(
                  color: Theme.of(context).colorScheme.surface,
                  child: SafeArea(
                      top: false,
                      child: bounded(Padding(
                          padding: const EdgeInsets.all(12),
                          child: SizedBox(
                              width: double.infinity, child: footer))))),
        );
      });
}
