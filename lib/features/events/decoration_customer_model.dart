import 'package:intl/intl.dart';

import '../../repositories/cities_repository.dart';
import '../../repositories/events_repository.dart';
import 'decoration_catalog.dart';

typedef DecorItem = Map<String, dynamic>;

const decorCustomFields = {
  'theme': 'Theme',
  'colors': 'Colours',
  'setup': 'Setup and placement',
  'extras': 'Extras and add-ons',
};

/// Earlier clients also copied requirements into the free-form notes.
Iterable<String> decorRequirements(Map request, String notes) sync* {
  final custom = request['customization'];
  if (request['kind'] != 'DECORATION' || custom is! Map) return;
  for (final field in decorCustomFields.entries) {
    final value = custom[field.key];
    if (value is String &&
        value.trim().isNotEmpty &&
        !notes.contains(': $value')) {
      yield '${field.value}: $value';
    }
  }
}

final _rupees = NumberFormat.decimalPattern('en_IN');
String decorPrice(int value) => '₹${_rupees.format(value)}';
String decorDate(DateTime day) => DateFormat('d MMM yyyy', 'en_US').format(day);

/// Use the same calendar day as the server's availability check, including
/// when the customer is planning an event from a different time zone.
const _ist = Duration(hours: 5, minutes: 30);
DateTime decorToday() {
  final now = DateTime.now().toUtc().add(_ist);
  return DateTime(now.year, now.month, now.day);
}

DateTime decorInstant(DateTime date, int hour, int minute) =>
    DateTime.utc(date.year, date.month, date.day, hour, minute).subtract(_ist);

int decorTotal(Iterable<DecorItem> items) =>
    items.fold(0, (sum, item) => sum + (item['price'] as num).round());

List<String> decorPhotos(Map data) => (data['photos'] as List? ?? [])
    .whereType<String>()
    .where((url) => url.trim().isNotEmpty)
    .toList();

class DecorSearch {
  const DecorSearch({
    required this.city,
    required this.day,
    required this.guests,
    required this.category,
    required this.choice,
    this.initialEventType = '',
    this.minPrice = 0,
    this.maxPrice,
  });
  final CityEntry city;
  final DateTime day;
  final int guests, minPrice;
  final int? maxPrice;
  final String category, choice, initialEventType;

  String get function {
    if (category == 'wedding') {
      final event = initialEventType == 'Engagement' ? 'Engagement' : 'Wedding';
      return '$event · $choice';
    }
    if (choice == 'other' && initialEventType == 'Memorial') return 'Memorial';
    return DecorationCatalog.functions[choice]!;
  }

  bool get hasBudget => minPrice > 0 || maxPrice != null;

  DecorSearch change({DateTime? day, String? choice}) => DecorSearch(
        city: city,
        day: day ?? this.day,
        guests: guests,
        initialEventType: initialEventType,
        category: category,
        choice: choice ?? this.choice,
        minPrice: minPrice,
        maxPrice: maxPrice,
      );

  bool matches(DecorItem item, {bool checkBudget = true}) {
    // Older catalogues have no function or community metadata.
    if (item['packageCategory'] != null) {
      if (item['packageCategory'] != category) return false;
      final key = category == 'wedding' ? 'community' : 'otherFunctionType';
      if (item[key] != choice) return false;
    }
    final price = item['price'] as num;
    return !checkBudget ||
        (price >= minPrice && (maxPrice == null || price <= maxPrice!));
  }

  Future<List<Decorator>> discover(
    EventsRepository repo, {
    String? vendorId,
    int? limit,
    int? offset,
  }) async {
    final data = await repo.discover(
      'DECORATION',
      city.id,
      day: day.toIso8601String().substring(0, 10),
      vendorId: vendorId,
      packageCategory: vendorId == null ? category : null,
      choice: vendorId == null ? choice : null,
      minPrice: vendorId == null && minPrice > 0 ? minPrice : null,
      maxPrice: vendorId == null ? maxPrice : null,
      limit: limit,
      offset: offset,
    );
    // Once inside a decorator's menu the budget filter no longer applies.
    if (vendorId != null) {
      return data
          .where((row) => row['businessId'] == vendorId)
          .map(Decorator.new)
          .toList();
    }
    return data
        .map(Decorator.new)
        .where((vendor) =>
            vendor.packages.any((item) => matches(item)) ||
            (!hasBudget && vendor.services.isNotEmpty))
        .toList();
  }

  Map<String, dynamic> request({
    required String requestId,
    required Decorator vendor,
    required List<DecorItem> items,
    required DateTime start,
    required DateTime end,
    required String location,
    required String notes,
    required Map<String, String> customization,
  }) =>
      {
        'eventType': function,
        'guestCount': guests,
        'startTime': start.toUtc().toIso8601String(),
        'endTime': end.toUtc().toIso8601String(),
        'location': location.trim(),
        'notes': notes.trim(),
        'cityId': city.id,
        'services': ['DECORATION'],
        'clientRequestId': requestId,
        'targetBusinessId': vendor.id,
        'serviceRequest': {
          'itemIds': [for (final item in items) item['id']],
          'expectedEstimate': decorTotal(items),
          'customization': {
            for (final entry in customization.entries)
              if (decorCustomFields.containsKey(entry.key) &&
                  entry.value.trim().isNotEmpty)
                entry.key: entry.value.trim(),
          },
        },
      };
}

class Decorator {
  Decorator(Map<String, dynamic> data)
      : id = data['businessId'] as String,
        name = data['name'] as String? ?? 'Decorator',
        location = data['location'] as String? ?? '',
        catalogue = data['catalogue'] as Map? ?? const {} {
    for (final raw in (catalogue['items'] as List? ?? []).whereType<Map>()) {
      if (raw['active'] == false ||
          raw['price'] is! num ||
          raw['id'] is! String) {
        continue;
      }
      final item = DecorItem.from(raw);
      if (item['addon'] == true) {
        addons.add(item);
      } else if (item['kind'] == 'PACKAGE') {
        packages.add(item);
      } else if (item['kind'] == 'ITEM') {
        services.add(item);
      }
    }
  }

  final String id, name, location;
  final Map catalogue;
  final packages = <DecorItem>[],
      services = <DecorItem>[],
      addons = <DecorItem>[];

  List<String> get photos => {
        ...decorPhotos(catalogue),
        for (final item in [...packages, ...services]) ...decorPhotos(item),
      }.toList();

  String pricing(DecorSearch query) {
    final prices = packages
        .where((p) => query.matches(p))
        .map((p) => (p['price'] as num).round())
        .toList()
      ..sort();
    return prices.isEmpty
        ? 'Individual services available'
        : 'Packages from ${decorPrice(prices.first)}';
  }
}
