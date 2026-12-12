import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'auth_repository.dart';

/// A serviceable city from the admin cities master (GET /cities). The home
/// location picker lists these (replacing the old hardcoded list), and the
/// picked city's [id] scopes location-specific content: bannersProvider /
/// dealsProvider send `cityId` so the backend returns global entries plus the
/// ones targeted at this city (OLX-style city scoping, managed from the
/// super-admin portal's Cities page).
class CityEntry {
  final String id;
  final String name;
  final String state;
  final double lat;
  final double lng;

  const CityEntry({
    required this.id,
    required this.name,
    required this.state,
    required this.lat,
    required this.lng,
  });

  String get displayName => '$name, $state';

  factory CityEntry.fromJson(Map<String, dynamic> json) {
    num? asNum(dynamic value) {
      if (value is num) return value;
      if (value is String) return num.tryParse(value);
      return null;
    }

    return CityEntry(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      state: json['state']?.toString() ?? '',
      lat: asNum(json['lat'])?.toDouble() ?? 0,
      lng: asNum(json['lng'])?.toDouble() ?? 0,
    );
  }
}

final citiesRepositoryProvider = Provider<CitiesRepository>((ref) {
  return CitiesRepository(ref.watch(dioProvider));
});

class CitiesRepository {
  final Dio _dio;

  CitiesRepository(this._dio);

  Future<Map<String, dynamic>?> resolvePlace({
    required String locality,
    required String state,
    required double lat,
    required double lng,
  }) async {
    final result = await _dio.post('/cities/resolve-place', data: {
      'locality': locality.trim(),
      'state': state.trim(),
      'lat': lat,
      'lng': lng,
    });
    return result.data is Map
        ? Map<String, dynamic>.from(result.data as Map)
        : null;
  }

  Future<List<CityEntry>> getActive() async {
    final res =
        await _dio.get('/cities', queryParameters: {'isActive': 'true'});
    return (res.data as List)
        .map((json) => CityEntry.fromJson(json as Map<String, dynamic>))
        .where((c) => c.id.isNotEmpty && c.name.isNotEmpty)
        .toList();
  }
}

/// Keep one bounded snapshot for startup reads and open pickers.
final citiesProvider = FutureProvider<List<CityEntry>>((ref) async {
  final timer = Timer(const Duration(minutes: 10), ref.invalidateSelf);
  ref.onDispose(timer.cancel);
  return ref.watch(citiesRepositoryProvider).getActive();
});

/// Only a live service-area identity can scope content.
final currentCityProvider = StateProvider<CityEntry?>((ref) => null);

CityEntry? activeCityById(List<CityEntry> cities, String? id) {
  if (id == null || id.isEmpty) return null;
  return cities.where((city) => city.id == id).firstOrNull;
}

CityEntry? resolveLiveCity(List<CityEntry> cities, CityEntry? saved) {
  if (saved == null) return null;
  return activeCityById(cities, saved.id);
}

/// Common Indian aliases → catalog official names (lowercase).
const cityAliases = <String, String>{
  'trivandrum': 'thiruvananthapuram',
  'tvm': 'thiruvananthapuram',
  'tiruvalla': 'thiruvalla',
  'cochin': 'kochi',
  'calicut': 'kozhikode',
  'bengaluru': 'bangalore',
  'bombay': 'mumbai',
  'madras': 'chennai',
};

/// Resolve a confirmed or entered city without accepting a partial match.
CityEntry? matchExactCity(List<CityEntry> cities, String label) {
  final parts = label.split(',');
  final name = canonicalizeCityQuery(parts.first);
  if (name.isEmpty || parts.length > 2) return null;
  final state = parts.length == 2 ? _canonicalCityState(parts.last) : '';
  CityEntry? matched;
  for (final city in cities) {
    if (canonicalizeCityQuery(city.name) != name ||
        (state.isNotEmpty && _canonicalCityState(city.state) != state)) {
      continue;
    }
    if (matched != null) return null;
    matched = city;
  }
  return matched;
}

/// A map locality may be a village. If it isn't listed, use an exact,
/// unambiguous same-state city name from the address.
CityEntry? matchPinnedCity(
  List<CityEntry> cities, {
  required String localityLabel,
  required String address,
  required String? region,
}) {
  final locality = matchExactCity(cities, localityLabel);
  if (locality != null) return locality;
  final state = _canonicalCityState(region ?? '');
  if (state.isEmpty) return null;

  final names = address.split(',').map(canonicalizeCityQuery).toSet();
  CityEntry? matched;
  for (final city in cities) {
    final name = canonicalizeCityQuery(city.name);
    if (name.isEmpty ||
        _canonicalCityState(city.state) != state ||
        !names.contains(name)) {
      continue;
    }
    if (matched != null) return null;
    matched = city;
  }
  return matched;
}

String _canonicalCityState(String raw) {
  final state = raw.trim().toLowerCase();
  return state == 'keralam' ? 'kerala' : state;
}

String canonicalizeCityQuery(String raw) {
  final q = raw.trim().toLowerCase();
  return cityAliases[q] ?? q;
}

Set<String> citySearchKeys(CityEntry c) {
  final name = c.name.trim().toLowerCase();
  final keys = <String>{
    name,
    c.state.trim().toLowerCase(),
    c.displayName.trim().toLowerCase(),
  };
  for (final e in cityAliases.entries) {
    if (e.value == name) keys.add(e.key);
  }
  return keys;
}

bool cityMatchesQuery(CityEntry c, String raw) {
  final q = raw.trim().toLowerCase();
  if (q.isEmpty) return true;
  final expanded = canonicalizeCityQuery(q);
  for (final key in citySearchKeys(c)) {
    if (key.contains(q) || (expanded != q && key.contains(expanded))) {
      return true;
    }
  }
  return false;
}

/// Partial matches belong only in the suggestion list.
CityEntry? matchTypedCity(List<CityEntry> cities, String raw) =>
    matchExactCity(cities, raw);
