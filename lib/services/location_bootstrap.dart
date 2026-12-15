import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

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
}) async {
  final owner = _owner(ref);
  if (owner == null) return;
  final label = locationLabel([address]);
  ref.read(currentAddressProvider.notifier).state = label;
  ref.read(selectedLocationProvider.notifier).state =
      (lat: lat, lng: lng, address: label);
  ref.read(currentCityProvider.notifier).state = city;

  try {
    await _storage.write(
      key: _locationKey(owner),
      value: jsonEncode({
        'version': 2,
        'address': label,
        'lat': lat,
        'lng': lng,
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
      final lat = (data['lat'] as num).toDouble();
      final lng = (data['lng'] as num).toDouble();
      final address = locationLabel([data['address'] as String]);
      ref.read(currentAddressProvider.notifier).state = address;
      ref.read(selectedLocationProvider.notifier).state =
          (lat: lat, lng: lng, address: address);
      ref.read(currentCityProvider.notifier).state = null;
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
  // 2. First run — GPS auto-detect.
  try {
    final pos = await ref.read(locationServiceProvider).getCurrentPosition();
    if (pos == null || _owner(ref) != owner) return;
    final fix = await ref
        .read(locationServiceProvider)
        .describePosition(pos)
        .timeout(const Duration(seconds: 8));

    // Match the structured locality and state so feeds scope correctly.
    List<CityEntry> cities = const [];
    try {
      cities = await ref.read(citiesProvider.future);
    } catch (e) {
      debugPrint('Cities load for location bootstrap failed: $e');
    }
    if (_owner(ref) != owner || ref.read(selectedLocationProvider) != null) {
      return;
    }
    final city = matchExactCity(cities, fix.cityLabel ?? '');

    await applyLocation(
      ref,
      address: fix.address,
      lat: pos.latitude,
      lng: pos.longitude,
      city: city,
    );
  } catch (e) {
    debugPrint('Location auto-detect failed: $e');
  }
}

/// Refresh the live GPS pin after the user turns location back on.
Future<void> refreshLiveLocationFromGps(WidgetRef ref) async {
  final owner = _owner(ref);
  if (owner == null) return;
  final before = ref.read(selectedLocationProvider);
  try {
    final pos = await ref
        .read(locationServiceProvider)
        .getCurrentPosition(fallbackToLastKnown: true);
    if (pos == null || _owner(ref) != owner) return;
    final fix = await ref
        .read(locationServiceProvider)
        .describePosition(pos)
        .timeout(const Duration(seconds: 8));
    List<CityEntry> cities = const [];
    try {
      cities = await ref.read(citiesProvider.future);
    } catch (_) {}
    if (_owner(ref) != owner || ref.read(selectedLocationProvider) != before) {
      return;
    }
    await applyLocation(
      ref,
      address: fix.address,
      lat: pos.latitude,
      lng: pos.longitude,
      city: matchExactCity(cities, fix.cityLabel ?? ''),
    );
  } catch (e) {
    debugPrint('Live location refresh failed: $e');
  }
}
