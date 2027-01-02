import 'photography_calendar_math.dart';

// The studio uses civil times in India even on a device in a different zone.
typedef StudioRow = Map<String, dynamic>;
const _ist = Duration(hours: 5, minutes: 30);
DateTime studioNow() => DateTime.now().toUtc().add(_ist);
DateTime? studioTime(Object? value) => PhotographyCalendarMath.inIndia(value);
String _text(dynamic value, [String fallback = '']) =>
    value is String && value.trim().isNotEmpty ? value.trim() : fallback;
int _amount(dynamic n) => n is num ? n.round() : int.tryParse('$n') ?? 0;

enum StudioFilter {
  requests('Requests'),
  upcoming('Upcoming'),
  waiting('Awaiting customer'),
  all('All'),
  attention('Needs attention'),
  production('Pending deliveries'),
  balance('Outstanding balance'),
  history('Booking history');

  const StudioFilter(this.label);
  final String label;
}

class Shoot {
  const Shoot(this.title, this.start, this.end);
  final String title;
  final DateTime start, end;
  static Shoot? parse(Map row) {
    final start = studioTime(row['startAt'] ?? row['startTime']);
    final end = studioTime(row['endAt'] ?? row['endTime']);
    return start == null
        ? null
        : Shoot(_text(row['title'], 'Shoot'), start, end ?? start);
  }
}

class StudioBooking {
  StudioBooking._(this.id, this.row, this.offline, DateTime now) {
    details = row['details'] as Map? ?? const {};
    quote = row['lastQuote'] as Map? ?? const {};
    final schedule = offline ? details['schedule'] as List? : null;
    sessions = [
      for (final session in (schedule?.isNotEmpty == true ? schedule! : [row])
          .whereType<Map>())
        if (Shoot.parse(session) case final shoot?) shoot,
    ]..sort((a, b) => a.start.compareTo(b.start));
    past = sessions.isNotEmpty && sessions.every((s) => !s.end.isAfter(now));
    state = _state(now);
  }
  final String id;
  final StudioRow row;
  final bool offline;
  late final Map details, quote;
  late final List<Shoot> sessions;
  late final bool past;
  late final String state;

  // Use the reserved interval when it differs from the original enquiry.
  // A multi-session outside booking has one identity and one balance.
  static List<StudioBooking> collect(
    String businessId,
    List<StudioRow> plans,
    List<StudioRow> calendar, {
    DateTime? asOf,
  }) {
    final now = asOf ?? studioNow();
    final byId = <String, StudioBooking>{};
    for (final p in plans) {
      if (p['targetBusinessId'] != null &&
          p['targetBusinessId'] != businessId) {
        continue;
      }
      if (!(p['services'] as List? ?? const []).contains('PHOTOGRAPHY')) {
        continue;
      }
      final id = _text(p['id']);
      if (id.isNotEmpty) {
        byId['online:$id'] = StudioBooking._(id, p, false, now);
      }
    }
    for (final c in calendar) {
      if (c['businessId'] != null && c['businessId'] != businessId) continue;
      final plan = _text(c['planId']);
      if (c['source'] == 'gixbee' && plan.isNotEmpty) {
        final existing = byId['online:$plan'];
        byId['online:$plan'] = StudioBooking._(
            plan,
            {
              'id': plan,
              'eventType': c['title'],
              'location': c['location'],
              'bookingStatus': c['status'],
              ...?existing?.row,
              'startAt': c['startAt'],
              'endAt': c['endAt'],
            },
            false,
            now);
        continue;
      }
      final d = c['details'] as Map? ?? const {};
      if (c['source'] != 'offline' ||
          d['removedSession'] == true ||
          c['title'] == 'Unavailable' ||
          c['planId'] != null ||
          (d['service'] != null && d['service'] != 'PHOTOGRAPHY')) {
        continue;
      }
      final id = _text(d['bookingId'], _text(c['id']));
      if (id.isEmpty) continue;
      if (!byId.containsKey('offline:$id') || c['id'] == id) {
        byId['offline:$id'] = StudioBooking._(id, c, true, now);
      }
    }
    return byId.values.toList();
  }

  String get title =>
      _text(offline ? row['title'] : row['eventType'], 'Photography shoot');
  String get client => _text(
        offline ? details['client'] : row['customerName'],
        offline ? 'Offline booking' : 'Customer',
      );
  String get venue => _text(offline ? details['venue'] : row['location']);
  String get phone => offline ? _text(details['phone']) : '';
  String get notes => _text(offline ? details['notes'] : row['notes']);
  bool get legacy => offline && details['bookingId'] == null;
  DateTime? get until =>
      studioTime(offline ? details['holdUntil'] : quote['expiresAt']);
  int? get total {
    final n = offline ? details['total'] : quote['amount'];
    return n == null ? null : _amount(n);
  }

  int get paid => offline
      ? _amount(details['paid'])
      : quote['paidAmount'] != null
          ? _amount(quote['paidAmount'])
          : quote['vendorReceivedAt'] != null
              ? total ?? 0
              : 0;
  int get refunded => offline
      ? _amount(details['refunded'])
      : quote['vendorRefundSentAt'] == null
          ? 0
          : _amount(quote['refundAmount']);
  int get refundable => offline && state == 'cancelled'
      ? (paid - refunded).clamp(0, paid).toInt()
      : 0;
  int get due => ((total ?? 0) - paid).clamp(0, 1 << 52).toInt();
  bool get reviewPayment =>
      !offline &&
      (quote['customerPaidAt'] != null && quote['vendorReceivedAt'] == null ||
          (quote['milestones'] as List? ?? const []).whereType<Map>().any(
                (x) => const {
                  'REPORTED',
                  'PENDING',
                  'SUBMITTED',
                }.contains(x['reportStatus']),
              ));
  bool get delivered => offline
      ? (details['delivery']?['phase'] == 'delivered')
      : _amount(quote['deliveryCount']) > 0 &&
          _amount(quote['deliveryCount']) == _amount(quote['deliveredCount']);
  bool get active => state == 'confirmed' || state == 'change';
  bool get hold => state == 'hold';
  bool get closed =>
      const {'declined', 'cancelled', 'expired', 'completed'}.contains(state);

  String _state(DateTime now) {
    // The calendar returns the hold deadline as the release time for expired holds.
    if (offline &&
        details['bookingState'] == 'hold' &&
        until != null &&
        !until!.isAfter(now) &&
        (row['cancelledAt'] == null ||
            studioTime(row['cancelledAt']) == until)) {
      return 'expired';
    }
    if (row['cancelledAt'] != null) return 'cancelled';
    if (offline) {
      final status = details['bookingState'];
      if (status == 'hold' && until?.isAfter(now) != true) return 'expired';
      return status == 'completed' || status == 'hold' || status == 'cancelled'
          ? status
          : 'confirmed';
    }
    if (row['photographyDeclined'] == true) return 'declined';
    return switch (quote['status'] ?? row['bookingStatus']) {
      'OFFERED' => until?.isAfter(now) == false ? 'expired' : 'quoted',
      'CONFIRMED' => 'confirmed',
      'CANCEL_REQUESTED' => 'change',
      'COMPLETED' => 'completed',
      'DECLINED' || 'WITHDRAWN' => 'declined',
      'CANCELLED' => 'cancelled',
      'EXPIRED' => 'expired',
      _ => past ? 'expired' : 'request',
    };
  }

  String get label => switch (state) {
        'hold' => 'Temporary hold',
        'request' => 'New request',
        'quoted' => 'Quote sent',
        'change' => 'Cancellation requested',
        'declined' => 'Declined',
        'expired' => 'Expired',
        'cancelled' => 'Cancelled',
        'completed' => 'Completed',
        _ => reviewPayment
            ? 'Verify payment'
            : !past
                ? 'Confirmed'
                : delivered
                    ? 'Delivered'
                    : details['delivery']?['phase'] == 'ready'
                        ? 'Ready for delivery'
                        : 'Delivery pending',
      };

  String? get task {
    if (state == 'change') return 'Cancellation / date changes';
    if (refundable > 0 || (!offline && quote['refundPending'] == true)) {
      return 'Record refunds';
    }
    if (active && reviewPayment) return 'Verify payments';
    if (active && past && total != null && due == 0 && delivered) {
      return 'Close finished bookings';
    }
    return null;
  }

  bool matches(StudioFilter filter) => switch (filter) {
        StudioFilter.requests => state == 'request',
        StudioFilter.upcoming => active && !past,
        StudioFilter.waiting => state == 'quoted' || hold,
        StudioFilter.attention => task != null,
        StudioFilter.production => active && past && !delivered,
        StudioFilter.balance => active && due > 0,
        StudioFilter.history => closed,
        StudioFilter.all => true,
      };
  bool contains(String query) {
    final q = query.trim().toLowerCase();
    return q.isEmpty ||
        [
          title,
          client,
          phone,
          venue,
          id,
        ].any((v) => v.toLowerCase().contains(q));
  }
}
