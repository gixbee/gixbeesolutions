import 'package:intl/intl.dart';

typedef RentalRow = Map<String, dynamic>;

List<RentalRow> rentalRows(dynamic list) => [
      if (list is List)
        for (final row in list.whereType<Map>()) Map<String, dynamic>.from(row),
    ];

// Use UTC fields for Kolkata wall times so device timezone and DST cannot
// move a booking across days. Only convert to an instant at the API boundary.
const rentalOffset = Duration(hours: 5, minutes: 30);
DateTime rentalClock(DateTime instant) => instant.toUtc().add(rentalOffset);
DateTime rentalDay(DateTime wall) =>
    DateTime.utc(wall.year, wall.month, wall.day);
DateTime? rentalTime(dynamic value) {
  final raw = value?.toString() ?? '';
  final instant = DateTime.tryParse(raw);
  if (instant == null) return null;
  return rentalClock(instant.isUtc ? instant : DateTime.parse('${raw}Z'));
}

String rentalDateKey(DateTime day) => DateFormat('yyyy-MM-dd').format(day);
String rentalDateTime(dynamic value) {
  final time = rentalTime(value);
  return time == null ? '—' : DateFormat('d MMM yyyy, h:mm a').format(time);
}

String rentalSlot(RentalRow b) =>
    '${rentalDateTime(b["startTime"])} – ${rentalDateTime(b["endTime"])} IST';

enum RentalAvailability { open, partial, full, disabled }

class RentalDayState {
  const RentalDayState(this.state, this.free, this.slots, this.override);
  final RentalAvailability state;
  final int free;
  final List<RentalRow> slots;
  final RentalRow? override;
}

class RentalSchedule {
  RentalSchedule(RentalRow data)
      : items = rentalRows(data['items']),
        bookings = rentalRows(data['bookings']),
        operators = rentalRows(data['operators']),
        isOwner = data['isOwner'] == true {
    for (final override in rentalRows(data['overrides'])) {
      _overrides['${override["itemId"]}/${override["date"]}'] = override;
    }
    for (final row in bookings) {
      if (!activeRental(row)) continue;
      (_slots[row['itemId']] ??= []).add(row);
    }
  }
  final List<RentalRow> items, bookings, operators;
  final bool isOwner;
  final _slots = <String, List<RentalRow>>{};
  final _overrides = <String, RentalRow>{};

  RentalDayState day(RentalRow item, DateTime day) {
    final id = item['id'];
    final override = _overrides['$id/${rentalDateKey(day)}'];
    final buffer = Duration(minutes: item['bufferMinutes'] ?? 0);
    final end = day.add(const Duration(days: 1));
    final changes = <DateTime, int>{};
    final slots = <RentalRow>[];
    for (final row in _slots[id] ?? const <RentalRow>[]) {
      final start = rentalTime(row['startTime'])!;
      final until =
          (rentalTime(row['busyUntil']) ?? rentalTime(row['endTime'])!)
              .add(buffer);
      if (!start.isBefore(end) || !until.isAfter(day)) continue;
      slots.add(row);
      final begin = start.isBefore(day) ? day : start;
      final count = row['quantity'] as int? ?? 1;
      changes[begin] = (changes[begin] ?? 0) + count;
      changes[until] = (changes[until] ?? 0) - count;
    }
    var peak = 0, used = 0;
    final quantity = item['quantity'] as int? ?? 1;
    final close = day.add(const Duration(hours: 22));
    final open = day.add(const Duration(hours: 6));
    var previous = open;
    var gap = false;
    // Simultaneous end/start events share a boundary and never double count.
    for (final t in changes.keys.toList()..sort()) {
      if (used == 0 && t.isAfter(open) && previous.isBefore(close)) gap = true;
      previous = t;
      used += changes[t]!;
      if (used > peak) peak = used;
    }
    final manuallyFull = override?['state'] == 'full';
    final key = rentalDateKey(day);
    final weekdays = item['availableWeekdays'] as List?;
    final disabled = override?['state'] == 'disabled' ||
        item['isAvailable'] == false ||
        (weekdays?.isNotEmpty == true && !weekdays!.contains(day.weekday)) ||
        (item['availableFrom'] != null &&
            key.compareTo(item['availableFrom']) < 0) ||
        (item['availableUntil'] != null &&
            key.compareTo(item['availableUntil']) > 0);
    final free = (quantity - peak).clamp(0, quantity);
    final full = quantity == 1 ? !gap && !previous.isBefore(close) : free == 0;
    return RentalDayState(
        manuallyFull
            ? RentalAvailability.full
            : disabled
                ? RentalAvailability.disabled
                : slots.isEmpty
                    ? RentalAvailability.open
                    : full
                        ? RentalAvailability.full
                        : RentalAvailability.partial,
        manuallyFull || disabled ? 0 : free,
        slots,
        override);
  }
}

String rentalStage(RentalRow row) => row['paymentStatus'] == 'EXPIRED' ||
        row['priceBreakdown']?['cancellationReason'] ==
            'OWNER_CONFIRMATION_TIMEOUT'
    ? 'Expired'
    : switch (row['status']) {
        'PENDING' || 'PENDING_OWNER_CONFIRMATION' => 'Pending',
        'TEMP_HOLD' || 'PAYMENT_PENDING' => 'Payment pending',
        'ACTIVE' || 'DISPATCHED' => 'Dispatched',
        'CONFIRMED' => 'Confirmed',
        'COMPLETED' || 'RETURNED' || 'RETURN_PENDING' => 'Returned',
        'EXPIRED' => 'Expired',
        'CANCELLED' || 'REJECTED' => 'Cancelled',
        _ => '${row['status'] ?? ''}',
      };
bool activeRental(RentalRow row) => const {
      'Confirmed',
      'Dispatched',
      'Payment pending',
      'Pending'
    }.contains(rentalStage(row));
