import 'package:intl/intl.dart';

/// Shared by owner preview, offline reservations and the customer checkout.
/// An empty rate map keeps the original hourly / daily booking behaviour.
class RentalPackages {
  RentalPackages.fromItem(this.item);
  final Map<String, dynamic> item;
  late final terms =
      Map<String, dynamic>.from(item['rentalTerms'] as Map? ?? {});
  static const labels = {
    'hourly': 'Hourly',
    'half_day': 'Half day (4 h)',
    'full_day': 'Full day',
    'per_unit_per_day': 'Per unit / day',
    '4h_40km': '4 h / 40 km',
    '8h_80km': '8 h / 80 km',
    'per_day': 'Per day (12 h)',
  };
  static const slabs = {'4h_40km': 4, '8h_80km': 8, 'per_day': 12};
  static final _format = NumberFormat('#,##,##0.##', 'en_IN');
  static String money(num amount) => '₹${_format.format(amount)}';
  late final Map<String, double> rates = {
    for (final key in labels.keys)
      if (terms['rates']?[key] is num && terms['rates'][key] > 0)
        key: (terms['rates'][key] as num).toDouble()
  };
  bool get isVehicle => terms['track'] == 'vehicle';
  int get initialHours => (item['minHoursToRent'] as int? ?? 1).clamp(3, 8784);
  int? vehicleHours(String mode) => slabs[mode];
  String label(String mode) => mode == 'full_day'
      ? 'Full day (${terms['fullDayHours']} h)'
      : labels[mode] ?? mode;
  double amount(String key) => double.tryParse('${terms[key]}') ?? 0;
  String get summary => rates.isEmpty
      ? [
          if (item['hourlyRate'] != null) '₹${item['hourlyRate']}/hr',
          if (item['dailyRate'] != null) '₹${item['dailyRate']}/day',
        ].join(' · ')
      : rates.entries
          .map((e) => '${money(e.value)} ${label(e.key)}')
          .join(' · ');

  String get billing => [
        if (isVehicle) ...[
          if (terms['rentalMode'] == 'self_drive')
            'Self-drive'
          else
            'With driver',
          if (terms['rentalMode'] == 'with_driver' && amount('driverBatta') > 0)
            'Driver batta ${money(amount('driverBatta'))} per vehicle',
          if (amount('nightHaltRate') > 0)
            'Night halt ${money(amount('nightHaltRate'))} per vehicle',
          if (amount('extraKmRate') > 0)
            'Extra kilometre ${money(amount('extraKmRate'))}',
        ] else ...[
          if (rates.containsKey('hourly')) 'Hourly rentals are prorated.',
          if (terms['minBillingMode'] == 'min_hours')
            'Minimum hourly bill is ${terms['minHours']} h.',
          if (terms['minBillingMode'] == 'min_half_day')
            'Under 4 h, the half-day rate applies.',
          if (rates.keys.any((key) => key != 'hourly'))
            'Part blocks are billed as whole blocks.',
        ],
        for (final key in [
          'fuelPolicy',
          'operatorPolicy',
          'deliveryPolicy',
          'tollsNote',
          'hub',
          'licence'
        ])
          if ('${terms[key] ?? ''}'.trim().isNotEmpty) '${terms[key]}',
        if ((item['bufferMinutes'] ?? 0) > 0)
          '${item['bufferMinutes']} min between bookings',
      ].join(' · ');

  double quote(String mode, Duration duration, {bool nightHalt = false}) {
    final rate = rates[mode]!;
    final hours = duration.inMilliseconds / Duration.millisecondsPerHour;
    if (isVehicle) {
      return rate +
          (terms['rentalMode'] == 'with_driver' ? amount('driverBatta') : 0) +
          (nightHalt ? amount('nightHaltRate') : 0);
    }
    if (mode == 'hourly') {
      if (terms['minBillingMode'] == 'min_half_day' && hours < 4) {
        return rates['half_day']!;
      }
      final minimum =
          terms['minBillingMode'] == 'min_hours' ? amount('minHours') : 0;
      return (rate * (hours < minimum ? minimum : hours) * 100).round() / 100;
    }
    final length = switch (mode) {
      'half_day' => 4,
      'full_day' => amount('fullDayHours'),
      _ => 24,
    };
    return (hours / length).ceil() * rate;
  }
}

/// Sweep overlapping reservations to account for concurrent units rather
/// than adding together consecutive bookings. Calendar overrides have no buffer.
int availableRentalUnits(
    Map<String, dynamic> item, DateTime start, DateTime end) {
  final stock = int.tryParse('${item['quantity']}') ?? 1;
  final gap = Duration(minutes: int.tryParse('${item['bufferMinutes']}') ?? 0);
  final events = <({DateTime at, int change})>[];
  for (final r
      in (item['bookedRanges'] as List? ?? const []).whereType<Map>()) {
    final a = DateTime.tryParse('${r['start']}');
    final b = DateTime.tryParse('${r['end']}');
    if (a == null || b == null) continue;
    final override = r['isOverride'] == true;
    final buffer = override ? Duration.zero : gap;
    if (!start.isBefore(b.add(buffer)) || !end.add(buffer).isAfter(a)) continue;
    final n = int.tryParse('${r['quantity']}') ?? stock;
    events.add((at: a, change: n));
    events.add((at: b.add(buffer), change: -n));
  }
  events.sort((a, b) => a.at.isAtSameMomentAs(b.at)
      ? a.change.compareTo(b.change)
      : a.at.compareTo(b.at));
  var used = 0;
  var peak = 0;
  for (final event in events) {
    used += event.change;
    if (used > peak) peak = used;
  }
  return (stock - peak).clamp(0, stock);
}
