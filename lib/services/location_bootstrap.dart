import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:geolocator/geolocator.dart';

import '../core/utils/location_label.dart';
import '../repositories/auth_repository.dart';
import '../repositories/cities_repository.dart';
import '../repositories/worker_repository.dart'; // selectedLocationProvider
import 'location_service.dart';

/// Restore the last address, but only reuse a service city checked against
/// the current master. Older builds assigned cities by proximity.
String _locationKey(String userId) => 'gx_saved_location_$userId';
const _storage = FlutterSecureStorage();

String? _owner(WidgetRef ref) =>
    ref.context.mounted ? ref.read(currentUserProvider).value?.id : null;

/// Apply a location to all providers and persist it.
Future<void> applyLocation(
  WidgetRef ref, {
  required String address,
  required double lat,
  required double lng,
  CityEntry? city,
  String? locationId,
}) async {
  final owner = _owner(ref);
  if (owner == null) return;
  final label = locationLabel([address]);
  ref.read(currentAddressProvider.notifier).state = label;
  ref.read(selectedLocationProvider.notifier).state =
      (lat: lat, lng: lng, address: label);
  ref.read(currentCityProvider.notifier).state = city;
  ref.read(currentPlaceIdProvider.notifier).state = locationId;

  try {
    await _storage.write(
      key: _locationKey(owner),
      value: jsonEncode({
        'version': 2,
        'address': label,
        'lat': lat,
        'lng': lng,
        if (locationId != null) 'locationId': locationId,
        if (city != null)
          'city': {
            'id': city.id,
            'name': city.name,
            'state': city.state,
            'lat': city.lat,
            'lng': city.lng,
          },
      }),
    );
  } catch (e) {
    debugPrint('Location persist failed: $e');
  }
}

/// Idempotent bootstrap — call once from MainWrapper. Restores the saved
/// location; when none exists, silently tries GPS (no dialogs beyond the OS
/// permission prompt). Failures leave the "Select Location" state untouched
/// so the user can still pick manually.
Future<void> ensureLocationInitialized(WidgetRef ref) async {
  final owner = _owner(ref);
  if (owner == null) return;
  if (ref.read(selectedLocationProvider) != null) return; // already set

  // Never migrate a legacy shared pin to an unknown account.
  try {
    final raw = await _storage.read(key: _locationKey(owner));
    if (_owner(ref) != owner) return;
    if (ref.read(selectedLocationProvider) != null) return;
    if (raw != null) {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final cityData =
          data['version'] == 2 ? data['city'] as Map<String, dynamic>? : null;
      final city = cityData == null ? null : CityEntry.fromJson(cityData);
      final placeId =
          data['version'] == 2 ? data['locationId'] as String? : null;
      final lat = (data['lat'] as num).toDouble();
      final lng = (data['lng'] as num).toDouble();
      final address = locationLabel([data['address'] as String]);
      ref.read(currentAddressProvider.notifier).state = address;
      ref.read(selectedLocationProvider.notifier).state =
          (lat: lat, lng: lng, address: address);
      ref.read(currentCityProvider.notifier).state = null;
      ref.read(currentPlaceIdProvider.notifier).state = placeId;
      if (city == null) return;
      final restored = ref.read(selectedLocationProvider);
      List<CityEntry> cities = const [];
      try {
        cities = await ref.read(citiesProvider.future);
      } catch (e) {
        debugPrint('Cities load for saved location rematch failed: $e');
        return;
      }
      if (_owner(ref) != owner ||
          ref.read(currentPlaceIdProvider) != placeId ||
          ref.read(selectedLocationProvider) != restored) {
        return;
      }
      ref.read(currentCityProvider.notifier).state =
          activeCityById(cities, city.id);
      return;
    }
  } catch (e) {
    debugPrint('Location restore failed: $e');
  }

  if (_owner(ref) != owner || ref.read(selectedLocationProvider) != null) {
    return;
  }
  await refreshLiveLocationFromGps(ref, fallbackToLastKnown: false);
}

/// First use requires a fresh fix. On resume the last GPS fix is also allowed.
Future<void> refreshLiveLocationFromGps(WidgetRef ref,
    {bool fallbackToLastKnown = true}) async {
  final owner = _owner(ref);
  if (owner == null) return;
  final before = ref.read(selectedLocationProvider);
  final beforePlace = ref.read(currentPlaceIdProvider);
  try {
    final pos = await ref
        .read(locationServiceProvider)
        .getCurrentPosition(fallbackToLastKnown: fallbackToLastKnown);
    if (pos == null || _owner(ref) != owner) return;
    final fix = await resolveGpsLocation(ref, pos);
    if (fix == null ||
        _owner(ref) != owner ||
        ref.read(currentPlaceIdProvider) != beforePlace ||
        ref.read(selectedLocationProvider) != before) {
      return;
    }
    await applyLocation(
      ref,
      address: fix.address,
      lat: pos.latitude,
      lng: pos.longitude,
      city: fix.city,
      locationId: fix.locationId,
    );
  } catch (e) {
    debugPrint('Live location refresh failed: $e');
  }
}

/// Outside service coverage, look up the actual town in the geographic master.
/// Never infer the district from the nearest service city or a street address.
Future<({String address, CityEntry? city, String? locationId})?>
    resolveGpsLocation(WidgetRef ref, Position position) async {
  final owner = _owner(ref);
  if (owner == null) return null;
  final fix = await ref
      .read(locationServiceProvider)
      .describePosition(position)
      .timeout(const Duration(seconds: 8));
  if (_owner(ref) != owner) return null;
  CityEntry? city;
  String? placeId;
  final label = fix.cityLabel;
  if (label != null) {
    const timeout = Duration(seconds: 3);
    try {
      final cities = await ref.read(citiesProvider.future).timeout(timeout);
      city = matchExactCity(cities, label);
    } catch (_) {
      // The geographic master can still be available.
    }
    if (_owner(ref) != owner) return null;
    final parts = label.split(',');
    if (city == null && parts.length == 2) {
      try {
        final place = await ref
            .read(citiesRepositoryProvider)
            .resolvePlace(
              locality: parts.first.trim(),
              state: parts.last.trim(),
              lat: position.latitude,
              lng: position.longitude,
            )
            .timeout(timeout);
        placeId = place?['id'] as String?;
      } catch (_) {
        // Keep the GPS pin even if it cannot be mapped.
      }
    }
  }
  if (_owner(ref) != owner) return null;
  return (address: fix.address, city: city, locationId: placeId);
}
