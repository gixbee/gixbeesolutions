import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../repositories/cities_repository.dart';
import '../../repositories/events_repository.dart';
import '../../shared/widgets/gx_calendar.dart';
import 'makeup_package_catalog.dart';
import 'makeup_service_catalog.dart';

typedef MakeupItem = Map<String, dynamic>;

final _currency = NumberFormat.decimalPattern('en_IN');
String makeupPrice(int amount) => '₹${_currency.format(amount)}';
String makeupDate(DateTime day) =>
    DateFormat('d MMM yyyy', 'en_US').format(day);

// Calendar dates are salon-local dates, independent of the customer's time zone.
DateTime makeupToday() {
  final now = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
  return DateTime(now.year, now.month, now.day);
}

Future<DateTime?> pickMakeupDay(BuildContext context, DateTime selected) {
  final today = makeupToday();
  return showGxCalendar(
    context,
    title: 'Event date',
    initialDate: selected.isBefore(today) ? today : selected,
    firstDate: today,
    lastDate: today.add(const Duration(days: 730)),
    accent: const Color(0xFFBE185D),
    accentGradient: const [Color(0xFFBE185D), Color(0xFFDB2777)],
  );
}

// The salon publishes the final discounted price. List price is display-only.
int _price(MakeupItem item) => (item['price'] as num).round();
int makeupTotal(Iterable<MakeupItem> items) =>
    items.fold(0, (sum, item) => sum + _price(item));

String? makeupRequestDate(Map? request) {
  if (request?['kind'] != 'MAKEUP' || request?['day'] == null) return null;
  final date = DateTime.tryParse(request!['day'].toString());
  return date == null ? null : makeupDate(date);
}

String? makeupRequirements(Map? request) {
  if (request?['kind'] != 'MAKEUP') return null;
  final custom = request?['customization'];
  final text = custom is Map ? custom['requirements']?.toString().trim() : null;
  return text == null || text.isEmpty ? null : text;
}

class MakeupStudio {
  MakeupStudio(Map<String, dynamic> data)
      : id = data['businessId'] as String,
        name = data['name'] as String,
        location = data['location'] as String? ?? '',
        specialty = (data['specialty'] as String? ?? '').trim(),
        rating = data['rating'] as num?,
        reviewCount = (data['reviewCount'] as num?)?.toInt() ?? 0,
        reviews =
            (data['reviewList'] as List? ?? []).whereType<Map>().toList() {
    final catalogue = data['catalogue'] as Map? ?? const {};
    final introduction = (catalogue['about'] as String? ?? '').trim();
    about = introduction.isEmpty
        ? (data['description'] as String? ?? '').trim()
        : introduction;
    final urls = <String>{};
    void addPhotos(Map row) {
      urls.addAll((row['photos'] as List? ?? [])
          .whereType<String>()
          .where((url) => url.trim().isNotEmpty));
    }

    addPhotos(catalogue);
    for (final raw in (catalogue['items'] as List? ?? []).whereType<Map>()) {
      if (raw['active'] == false ||
          raw['addon'] == true ||
          raw['id'] is! String ||
          raw['price'] is! num ||
          raw['name'] is! String) {
        continue;
      }
      final item = MakeupItem.from(raw);
      if (item['kind'] == 'PACKAGE') {
        packages.add(item);
      } else if (item['kind'] == 'ITEM' && item['categoryId'] is String) {
        services.add(item);
      } else {
        continue;
      }
      addPhotos(item);
    }
    photos.addAll(urls);
  }

  final String id, name, location, specialty;
  late final String about;
  final num? rating;
  final int reviewCount;
  final List<Map> reviews;
  final photos = <String>[];
  final packages = <MakeupItem>[];
  final services = <MakeupItem>[];

  Iterable<String> get specialties => {
        if (specialty.isNotEmpty) specialty,
        for (final p in packages)
          if (MakeupPackageCatalog.categories[p['packageCategory']]
              case final label?)
            label,
        for (final s in services) s['name'] as String,
      };
}

class MakeupSearch {
  const MakeupSearch({
    required this.city,
    required this.day,
    required this.gender,
    required this.individual,
    this.category = '',
    this.guests = 1,
    this.eventType = 'Makeup',
    this.events = const [],
    this.serviceIds = const [],
    this.minPrice = 0,
    this.maxPrice,
  });

  final CityEntry city;
  final DateTime day;
  final String category, gender, eventType;
  final bool individual;
  final List<String> events, serviceIds;
  final int guests, minPrice;
  final int? maxPrice;

  String get _day => day.toIso8601String().substring(0, 10);
  String get _audience => gender == 'male' ? 'men' : 'women';
  String get summary => [
        city.displayName,
        makeupDate(day),
        if (individual)
          'Individual Services'
        else
          MakeupPackageCatalog.categories[category],
        gender == 'male' ? 'Men' : 'Women',
        if (individual)
          for (final def in makeupServiceDefinitions)
            if (serviceIds.contains(def.id)) def.name,
        for (final id in events) MakeupPackageCatalog.events[gender]?[id],
      ].whereType<String>().join(' · ');

  MakeupSearch changeDay(DateTime day) => MakeupSearch(
        city: city,
        day: day,
        gender: gender,
        individual: individual,
        category: category,
        eventType: eventType,
        guests: guests,
        events: events,
        serviceIds: serviceIds,
        minPrice: minPrice,
        maxPrice: maxPrice,
      );

  List<MakeupItem> selectedServices(MakeupStudio studio) {
    final cheapest = <String, MakeupItem>{};
    for (final item in studio.services) {
      final id = item['categoryId'];
      if (item['audience'] != _audience || !serviceIds.contains(id)) continue;
      final old = cheapest[id];
      if (old == null || _price(item) < _price(old)) {
        cheapest[id as String] = item;
      }
    }
    return [
      for (final id in serviceIds)
        if (cheapest[id] case final item?) item
    ];
  }

  bool _inBudget(int price) =>
      price >= minPrice && (maxPrice == null || price <= maxPrice!);

  // Count each requested service once, or find one package covering *all*
  // events. Opening the menu still exposes the studio's complete catalogue.
  String? priceLabel(MakeupStudio studio) {
    if (individual) {
      final selected = selectedServices(studio);
      final total = makeupTotal(selected);
      if (selected.isEmpty ||
          selected.length != serviceIds.length ||
          !_inBudget(total)) {
        return null;
      }
      return '${selected.length} ${selected.length == 1 ? 'service' : 'services'} · ${makeupPrice(total)}';
    }
    int? from;
    for (final item in studio.packages) {
      if (item['packageCategory'] != category || item['gender'] != gender) {
        continue;
      }
      final covered = item['eventsCovered'] as List? ?? const [];
      if (!events.every(covered.contains)) continue;
      final price = _price(item);
      if (_inBudget(price) && (from == null || price < from)) from = price;
    }
    return from == null ? null : 'Packages from ${makeupPrice(from)}';
  }

  Future<List<MakeupStudio>> discover(EventsRepository repo,
      {required int limit, required int offset}) async {
    final entries = await repo.makeupStudios(
      cityId: city.id,
      day: _day,
      category: category,
      gender: gender,
      events: events,
      serviceIds: serviceIds,
      minPrice: minPrice,
      maxPrice: maxPrice,
      limit: limit,
      offset: offset,
    );
    return entries.map(MakeupStudio.new).toList();
  }

  Future<MakeupStudio?> studioFor(
      EventsRepository repo, String vendorId) async {
    final entries = await repo.makeupStudios(
        cityId: city.id, day: _day, vendorId: vendorId);
    return entries
        .where((row) => row['businessId'] == vendorId)
        .map(MakeupStudio.new)
        .firstOrNull;
  }

  Map<String, dynamic> request({
    required String requestId,
    required MakeupStudio studio,
    required List<MakeupItem> items,
    required String notes,
    required bool customise,
  }) =>
      {
        'clientRequestId': requestId,
        'eventType': eventType.trim().isEmpty ? 'Makeup' : eventType.trim(),
        'guestCount': guests,
        'location': city.displayName,
        'cityId': city.id,
        'targetBusinessId': studio.id,
        'services': ['MAKEUP'],
        'notes': customise ? '' : notes.trim(),
        'serviceRequest': {
          'day': _day,
          'itemIds': [for (final item in items) item['id']],
          'expectedEstimate': makeupTotal(items),
          if (customise) 'customization': {'requirements': notes.trim()},
        },
      };
}
