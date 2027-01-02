/// Shared by the venue overview, per-hall cards and bookings inbox.
String? hallBookingHallId(Map row) =>
    row['assignedHallId'] ?? row['requestedHallId'] ?? row['hallId'];

Map? hallPendingDate(Map row) =>
    (row['serviceRequest'] as Map?)?['rescheduleRequest'] as Map?;

/// Compare venue dates, not the device's local date. Events stay upcoming
/// throughout the day, matching the hall calendar's civil-date grouping.
String hallBookingFilter(Map row, {DateTime? now}) {
  final status = row['status'];
  final quote = row['quoteStatus'];
  if (const {'CANCELLED', 'OWNER_DECLINED', 'QUOTE_DECLINED', 'QUOTE_EXPIRED'}
          .contains(status) ||
      const {'DECLINED', 'EXPIRED', 'CANCELLED', 'COMPLETED'}.contains(quote)) {
    return 'history';
  }
  final instant = now ?? DateTime.now();
  final start = DateTime.tryParse('${row['startTime']}');
  if (start != null) {
    const ist = Duration(hours: 5, minutes: 30);
    final today = instant.toUtc().add(ist);
    final day = start.toUtc().add(ist);
    if (day.isBefore(DateTime.utc(today.year, today.month, today.day))) {
      return 'history';
    }
  }
  if (row['source'] == 'offline') return 'confirmed';
  if (hallPendingDate(row) != null ||
      quote == 'CANCEL_REQUESTED' && row['customerRequestedCancel'] != false) {
    return 'attention';
  }
  if (status == 'QUOTE_OFFERED' || quote == 'OFFERED') {
    final expiry = DateTime.tryParse('${row['quoteExpiresAt']}');
    return expiry != null && !expiry.isAfter(instant) ? 'history' : 'awaiting';
  }
  if (status == 'CUSTOMER_ACCEPTED' ||
      quote == 'CONFIRMED' ||
      quote == 'CANCEL_REQUESTED') {
    if (row['advanceAmount'] != null && row['advanceConfirmedAt'] == null) {
      return row['advanceReportedAt'] != null ? 'attention' : 'awaiting';
    }
    return 'confirmed';
  }
  return 'attention';
}

List<Map<String, dynamic>> combineHallBookings(
  List<Map<String, dynamic>> enquiries,
  List<Map<String, dynamic>> offline,
) {
  final rows = [
    ...enquiries,
    for (final item in offline) {...item, 'source': 'offline'},
  ];
  final now = DateTime.now();
  rows.sort((a, b) {
    final first = hallBookingFilter(a, now: now) == 'attention';
    final second = hallBookingFilter(b, now: now) == 'attention';
    if (first != second) return first ? -1 : 1;
    return '${a['startTime']}'.compareTo('${b['startTime']}');
  });
  return rows;
}
