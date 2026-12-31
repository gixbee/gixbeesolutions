import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../repositories/events_repository.dart';
import '../../repositories/rentals_repository.dart';
import 'rental_listing_options.dart';
import 'rental_packages.dart';
import 'rental_schedule.dart';
import 'rental_templates.dart';

typedef RentalDistrict = ({String id, String name, String state});

final rentalDistrictsProvider = FutureProvider.autoDispose((ref) async {
  final geography =
      await ref.watch(eventsRepositoryProvider).serviceGeography();
  return [
    for (final row in rentalRows(geography['districts']))
      if (row['id'] != null && row['name'] != null)
        (
          id: '${row['id']}',
          name: '${row['name']}',
          state: '${row['stateName'] ?? ''}'
        ),
  ];
});

final districtRentalsProvider = FutureProvider.autoDispose
    .family<List<RentalListing>, String>((ref, id) async {
  final cancel = CancelToken();
  ref.onDispose(cancel.cancel);
  final rows =
      await ref.watch(rentalsRepositoryProvider).districtCatalog(id, cancel);
  return rows.map(RentalListing.new).toList();
});

enum RentalTrack {
  equipment('Equipment & Event'),
  vehicle('Car & Traveller');

  const RentalTrack(this.title);
  final String title;
  Map<String, String> get groups =>
      this == vehicle ? vehicleGroups : equipmentGroups;
}

const rentalModes = {
  'all': 'All types',
  'with_driver': 'With driver',
  'self_drive': 'Self drive'
};

/// The displayed "From" amount and both budget filters use the same
/// one-unit estimate, before any deposit, delivery or optional extras.
class RentalListing {
  RentalListing(this.item);

  final RentalRow item;
  late final package = RentalPackages.fromItem(item);
  late final store = Map<String, dynamic>.from(item['store'] as Map? ?? {});
  late final name = '${item['name'] ?? 'Rental'}';
  late final providerName = '${store['name'] ?? item['vendorName'] ?? ''}';
  late final track = package.isVehicle ||
          (package.terms['track'] == null &&
              (item['category'] == 'VEHICLE' ||
                  store['specialty'] == 'vehicle'))
      ? RentalTrack.vehicle
      : RentalTrack.equipment;
  late final mode = package.terms['rentalMode'] as String?;
  late final group = (package.terms[
              track == RentalTrack.vehicle ? 'vehicleType' : 'categorySlug'] ??
          item['category'] ??
          'OTHER')
      .toString();
  late final category = track.groups[group] ?? rentalCategoryLabel(group);
  late final spec = [
    if (package.terms['seats'] case final int n)
      '$n passengers + driver (${n + 1} seats)',
    package.terms['variant']?.toString().trim() ??
        item['description']?.toString().trim() ??
        '',
  ].where((v) => v.isNotEmpty).join(' · ');
  late final _search = [
    name,
    providerName,
    category,
    spec,
    rentalSearchAliases[group] ?? '',
    package.terms['template'] ?? '',
    rentalModes[mode] ?? ''
  ].join(' ').toLowerCase();

  bool matches(List<String> words) => words.every(_search.contains);

  late final (int, String) price = _estimate();

  (int, String) _estimate() {
    if (package.rates.isEmpty) {
      final hourly = num.tryParse('${item['hourlyRate']}') ?? 0;
      final minimum = int.tryParse('${item['minHoursToRent']}') ?? 1;
      final daily = num.tryParse('${item['dailyRate']}');
      if (daily != null && (hourly == 0 || minimum >= 24)) {
        final days = (minimum / 24).ceil();
        return ((daily * days).round(), days == 1 ? 'per day' : '$days days');
      }
      return ((hourly * minimum).round(), '$minimum h');
    }
    final first = package.rates.keys.first;
    final duration =
        Duration(hours: package.vehicleHours(first) ?? package.initialHours);
    final amount = package.quote(first, duration);
    return (
      amount.round(),
      first == 'hourly' ? '${duration.inHours} h' : package.label(first)
    );
  }
}

typedef RentalBudget = ({int min, int? max});
const rentalBudgets = <String, RentalBudget>{
  'Any budget': (min: 0, max: null),
  'Under ₹2,000': (min: 0, max: 1999),
  '₹2,000 – ₹5,000': (min: 2000, max: 5000),
  '₹5,001 – ₹10,000': (min: 5001, max: 10000),
  '₹10,001+': (min: 10001, max: null),
};

bool inRentalBudget(RentalListing item, RentalBudget budget) =>
    item.price.$1 >= budget.min &&
    (budget.max == null || item.price.$1 <= budget.max!);
