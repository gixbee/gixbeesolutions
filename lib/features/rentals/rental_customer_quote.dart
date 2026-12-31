import 'rental_listing_options.dart';
import 'rental_packages.dart';
import 'rental_schedule.dart';

String rentalOpeningHours(RentalRow item) => rentalAvailabilitySummary(
      availableFrom: item['availableFrom'],
      availableUntil: item['availableUntil'],
      weekdays: parseWeekdays(item['availableWeekdays']),
      slotStart: item['slotStartMinute'],
      slotEnd: item['slotEndMinute'],
    );

/// IST wall time uses the same UTC fields as the provider's calendar. Only
/// [startInstant] and [endInstant] cross the API and inventory boundaries.
class RentalCustomerQuote {
  RentalCustomerQuote({
    required this.item,
    required this.start,
    required this.hours,
    required this.quantity,
    this.mode,
    this.delivery = false,
    this.nightHalt = false,
  });
  final RentalRow item;
  final DateTime start;
  final double hours;
  final int quantity;
  final String? mode;
  final bool delivery;
  final bool nightHalt;
  late final package = RentalPackages.fromItem(item);
  int get stock => item['quantity'] ?? 1;
  int get buffer => item['bufferMinutes'] ?? 0;
  num _amount(String field) => num.tryParse('${item[field]}') ?? 0;
  late final duration =
      Duration(minutes: validHours ? (hours * 60).round() : 0);
  DateTime get end => start.add(duration);
  DateTime get startInstant => start.subtract(rentalOffset);
  DateTime get endInstant => end.subtract(rentalOffset);
  bool get validHours => hours > 0 && hours <= 366 * 24 && (hours * 2) % 1 == 0;
  late final _windowError = _checkWindow();
  late final int available = _windowError == null
      ? availableRentalUnits(item, startInstant, endInstant)
      : 0;

  String? _checkWindow() {
    if (item['isAvailable'] == false) return 'This listing is unavailable.';
    if (!validHours) return 'Use half-hour increments, up to 366 days.';
    final minimum = item['minHoursToRent'] ?? 1;
    if (hours < minimum) return 'Minimum rental period is $minimum h.';
    final from = item['availableFrom'], until = item['availableUntil'];
    if ((from != null && rentalDateKey(start).compareTo(from) < 0) ||
        (until != null && rentalDateKey(end).compareTo(until) > 0)) {
      return 'Choose dates within the listing period.';
    }
    final days = parseWeekdays(item['availableWeekdays']);
    if (days.length < 7) {
      for (var date = rentalDay(start);
          !date.isAfter(end);
          date = date.add(const Duration(days: 1))) {
        if (!days.contains(date.weekday)) {
          return 'The provider is closed on one of these days.';
        }
      }
    }
    final open = item['slotStartMinute'], close = item['slotEndMinute'];
    if (open != null && close != null) {
      for (final time in [start, end]) {
        final minute = time.hour * 60 + time.minute;
        if (minute < open || minute > close) {
          return 'Choose pickup and return within opening hours.';
        }
      }
    }
    return null;
  }

  String? validate(DateTime now) {
    if (!startInstant.isAfter(now)) return 'Choose a future start time.';
    if (_windowError != null) return _windowError;
    if (quantity < 1 || quantity > stock) {
      return 'Choose a quantity between 1 and $stock.';
    }
    if (quantity > available) {
      return 'Choose a different time or reduce the quantity.';
    }
    if (total > 99999999) return 'The rental total exceeds the booking limit.';
    return null;
  }

  num get deposit => _amount('depositPerUnit') * quantity;
  num get deliveryFee => delivery ? _amount('deliveryFee') : 0;
  bool get _daily => hours >= 24 && _amount('dailyRate') > 0;

  late final num rent = _unitPrice() * quantity;
  num get total => rent + deposit + deliveryFee;
  num _unitPrice() {
    if (!validHours) return 0;
    if (mode != null) {
      return package.quote(mode!, duration, nightHalt: nightHalt);
    }
    if (_daily) return (hours / 24).ceil() * _amount('dailyRate');
    return (_amount('hourlyRate') * hours * 100).round() / 100;
  }

  String get billedAs {
    if (package.isVehicle) {
      return [
        '${package.label(mode!)} × $quantity',
        if (package.terms['rentalMode'] == 'with_driver' &&
            package.amount('driverBatta') > 0)
          'driver batta ${RentalPackages.money(package.amount('driverBatta') * quantity)}',
        if (nightHalt)
          'night halt ${RentalPackages.money(package.amount('nightHaltRate') * quantity)}',
      ].join(' + ');
    }
    final block = switch (mode) {
      'half_day' => 4,
      'full_day' => package.amount('fullDayHours').toInt(),
      'per_unit_per_day' => 24,
      null when _daily => 24,
      _ => 0,
    };
    if (block > 0) {
      final count = (hours / block).ceil();
      return '$count × $block h ${count == 1 ? 'block' : 'blocks'} · $quantity ${quantity == 1 ? 'unit' : 'units'}';
    }
    switch (package.terms['minBillingMode']) {
      case 'min_half_day' when hours < 4:
        return 'Half-day minimum · 4 h × $quantity';
      case 'min_hours' when hours < package.amount('minHours'):
        return 'Minimum bill · ${package.terms['minHours']} h × $quantity';
    }
    return '${hours.toStringAsFixed(hours % 1 == 0 ? 0 : 1)} h × $quantity';
  }
}
