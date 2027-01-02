/// Date grouping for photography bookings uses India Standard Time, matching
/// the Rust booking capacity validator's Asia/Kolkata business day.
/// Returned DateTime values contain IST clock components (no timezone label).
class PhotographyCalendarMath {
  const PhotographyCalendarMath._();
  static const _indiaOffset = Duration(hours: 5, minutes: 30);

  static DateTime? inIndia(Object? timestamp) {
    final parsed = DateTime.tryParse(timestamp?.toString() ?? '');
    return parsed?.toUtc().add(_indiaOffset);
  }

  static bool overlapsDay(Map row, DateTime day) {
    final start = inIndia(row['startAt']);
    final end = inIndia(row['endAt']);
    if (start == null || end == null || !end.isAfter(start)) return false;
    final dayStart = DateTime.utc(day.year, day.month, day.day);
    return start.isBefore(dayStart.add(const Duration(days: 1))) &&
        end.isAfter(dayStart);
  }

  static bool overlapsMonth(Map row, DateTime month) {
    final start = inIndia(row['startAt']);
    final end = inIndia(row['endAt']);
    if (start == null || end == null || !end.isAfter(start)) return false;
    final first = DateTime.utc(month.year, month.month);
    final next = DateTime.utc(month.year, month.month + 1);
    return start.isBefore(next) && end.isAfter(first);
  }

  static List<Map<String, dynamic>> onDay(
    List<Map<String, dynamic>> rows,
    DateTime day,
  ) =>
      rows.where((row) => overlapsDay(row, day)).toList()
        ..sort(
          (a, b) => (inIndia(a['startAt']) ?? DateTime.utc(1900)).compareTo(
            inIndia(b['startAt']) ?? DateTime.utc(1900),
          ),
        );
}

/// An owner can cover several functions under one booking. The calendar API
/// returns each covered interval separately, so group by booking and IST day.
class StudioCalendarIndex {
  StudioCalendarIndex({
    required List<Map<String, dynamic>> entries,
    required List<Map<String, dynamic>> plans,
    required this.limit,
    String? businessId,
    DateTime? now,
  }) : instant = (now ?? DateTime.now()).toUtc() {
    final bookedPlans = <String>{};
    for (final row in entries) {
      final start = PhotographyCalendarMath.inIndia(row['startAt']);
      final end = PhotographyCalendarMath.inIndia(row['endAt']);
      if (start == null || end == null || !end.isAfter(start)) continue;
      final meta = row['details'] as Map? ?? const {};
      final blocked =
          row['source'] == 'offline' && row['title'] == 'Unavailable';
      final expiry = meta['bookingState'] == 'hold'
          ? DateTime.tryParse('${meta['holdUntil']}')
          : null;
      final closed = row['cancelledAt'] != null ||
          expiry != null && !expiry.isAfter(instant);
      if (closed && blocked) continue;
      if (!closed &&
          expiry != null &&
          (refreshAt == null || expiry.isBefore(refreshAt!))) {
        refreshAt = expiry.toUtc();
      }
      if (row['planId'] is String) bookedPlans.add(row['planId']);
      _sessions.add((
        start: start,
        end: end,
        row: row,
        kind: blocked
            ? 'blocked'
            : closed
                ? 'closed'
                : 'booked',
      ));
    }
    for (final plan in plans) {
      if ((plan['services'] as List?)?.contains('PHOTOGRAPHY') != true ||
          (businessId != null &&
              plan['targetBusinessId'] != null &&
              plan['targetBusinessId'] != businessId) ||
          bookedPlans.contains(plan['id'])) {
        continue;
      }
      final quote = plan['lastQuote'] as Map?;
      final status = quote?['status'] ?? plan['bookingStatus'];
      if (const {
        'CONFIRMED',
        'CANCEL_REQUESTED',
        'COMPLETED',
      }.contains(status)) {
        continue;
      }
      final start = PhotographyCalendarMath.inIndia(plan['startTime']);
      final end = PhotographyCalendarMath.inIndia(plan['endTime']);
      if (start == null || end == null || !end.isAfter(start)) continue;
      final expiry = status == 'OFFERED'
          ? DateTime.tryParse('${quote?['expiresAt']}')
          : null;
      final closed = plan['cancelledAt'] != null ||
          plan['photographyDeclined'] == true ||
          const {
            'DECLINED',
            'WITHDRAWN',
            'EXPIRED',
            'CANCELLED',
          }.contains(status) ||
          (expiry != null && !expiry.isAfter(instant)) ||
          (status == null && !end.isAfter(indiaClock(instant)));
      if (!closed &&
          expiry != null &&
          (refreshAt == null || expiry.isBefore(refreshAt!))) {
        refreshAt = expiry.toUtc();
      }
      _sessions.add((
        start: start,
        end: end,
        kind: closed ? 'closed' : 'inquiry',
        row: {
          ...plan,
          'planId': plan['id'],
          'source': 'gixbee',
          'title': plan['eventType'],
          'status': status ?? (closed ? 'CLOSED' : 'INQUIRY'),
          'startAt': plan['startTime'],
          'endAt': plan['endTime'],
        },
      ));
    }
    _sessions.sort((a, b) => a.start.compareTo(b.start));
  }

  final DateTime instant;
  final int limit;
  DateTime? refreshAt;
  final _sessions = <({
    DateTime start,
    DateTime end,
    Map<String, dynamic> row,
    String kind
  })>[];
  final _days = <DateTime, StudioCalendarDay>{};

  static DateTime dayKey(DateTime date) =>
      DateTime.utc(date.year, date.month, date.day);
  static DateTime indiaClock(DateTime utc) =>
      utc.toUtc().add(const Duration(hours: 5, minutes: 30));
  static DateTime asInstant(DateTime civil) => DateTime.utc(
        civil.year,
        civil.month,
        civil.day,
        civil.hour,
        civil.minute,
      ).subtract(const Duration(hours: 5, minutes: 30));
  static String idOf(Map row) =>
      '${(row['details'] as Map?)?['bookingId'] ?? row['id']}';

  StudioCalendarDay day(DateTime civil) {
    final key = dayKey(civil);
    return _days.putIfAbsent(key, () {
      final result = StudioCalendarDay(limit);
      final endDay = key.add(const Duration(days: 1));
      for (final x in _sessions) {
        if (!x.start.isBefore(endDay)) break;
        if (!x.end.isAfter(key)) continue;
        switch (x.kind) {
          case 'blocked':
            result.block = x.row;
          case 'closed':
            result.closed[idOf(x.row)] = x.row;
          case 'inquiry':
            result.inquiries.add(x.row);
          default:
            (result.reserved[idOf(x.row)] ??= []).add(x.row);
        }
      }
      return result;
    });
  }

  DateTime? nextOpen(DateTime current) {
    for (var i = 1; i <= 730; i++) {
      final date = dayKey(current).add(Duration(days: i));
      if (day(date).available > 0) return date;
    }
    return null;
  }

  String? conflict(DateTime start, DateTime end, {String? editingId}) {
    if (!end.isAfter(start) || dayKey(start) != dayKey(end)) {
      return 'Choose a later end time on the same date.';
    }
    final d = day(start);
    if (d.block != null) return 'The studio is blocked on this date.';
    if (!d.reserved.containsKey(editingId) && d.reserved.length >= limit) {
      return 'The daily booking limit has been reached.';
    }
    for (final x in _sessions) {
      if (!x.start.isBefore(end)) break;
      if (x.kind != 'booked' ||
          !x.end.isAfter(start) ||
          idOf(x.row) == editingId) {
        continue;
      }
      if (x.row['source'] == 'offline' &&
          (x.row['details'] as Map?)?['service'] != 'PHOTOGRAPHY') {
        return 'An outside booking occupies this time.';
      }
    }
    return null;
  }
}

class StudioCalendarDay {
  StudioCalendarDay(this.limit);
  final int limit;
  final reserved = <String, List<Map<String, dynamic>>>{};
  final closed = <String, Map<String, dynamic>>{};
  final inquiries = <Map<String, dynamic>>[];
  Map<String, dynamic>? block;
  bool get held => reserved.values.any(
        (rows) => (rows.first['details'] as Map?)?['bookingState'] == 'hold',
      );
  int get available =>
      block != null || reserved.length >= limit ? 0 : limit - reserved.length;
}
