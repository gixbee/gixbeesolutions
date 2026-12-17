import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:gixbee/features/home/home_location_picker_screen.dart';
import 'package:gixbee/repositories/addresses_repository.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/cities_repository.dart';
import 'package:gixbee/shared/models/user.dart';
import 'package:gixbee/repositories/worker_repository.dart';
import 'package:gixbee/services/location_bootstrap.dart';
import 'package:gixbee/services/location_service.dart';

class _Location extends Fake implements LocationService {
  @override
  Future<Position?> getCurrentPosition(
          {bool fallbackToLastKnown = false}) async =>
      Position(
          latitude: 9.33,
          longitude: 76.69,
          timestamp: DateTime(2026),
          accuracy: 5,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 0,
          headingAccuracy: 0,
          speed: 0,
          speedAccuracy: 0);

  @override
  Future<({String address, String? cityLabel})> describePosition(
          Position position) async =>
      (address: 'Town road, Maramon, Kerala', cityLabel: 'Maramon, Kerala');
}

class _Places extends CitiesRepository {
  _Places() : super(Dio());
  final resolved = Completer<Map<String, dynamic>?>();
  final requested = Completer<(String, String, double, double)>();
  @override
  Future<Map<String, dynamic>?> resolvePlace({
    required String locality,
    required String state,
    required double lat,
    required double lng,
  }) {
    requested.complete((locality, state, lat, lng));
    return resolved.future;
  }
}

void main() {
  testWidgets('logout clears the pin and login restores only the next account',
      (tester) async {
    String pin(String address) =>
        jsonEncode({'address': address, 'lat': 12.4, 'lng': 74.5});
    FlutterSecureStorage.setMockInitialValues({
      'gx_saved_location': pin('Shared pin'),
      'gx_saved_location_b': pin('Office B'),
    });
    String? owner = 'a';
    late WidgetRef ref;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        currentUserProvider.overrideWith(
            (_) => owner == null ? null : User(id: owner, phone: 'test')),
      ],
      child: Consumer(builder: (context, widgetRef, _) {
        ref = widgetRef;
        return const SizedBox();
      }),
    ));
    await ref.read(currentUserProvider.future);
    await applyLocation(ref,
        address: 'Home A', lat: 1.2, lng: 2.3, locationId: 'place-a');
    expect(ref.read(currentPlaceIdProvider), 'place-a');
    owner = null;
    await forceLogoutToWelcomeFromWidget(ref);
    expect(ref.read(currentAddressProvider), 'Select Location');
    expect(ref.read(selectedLocationProvider), isNull);
    expect(ref.read(currentCityProvider), isNull);
    expect(ref.read(currentPlaceIdProvider), isNull);
    owner = 'b';
    ref.invalidate(currentUserProvider);
    await ref.read(currentUserProvider.future);
    await ensureLocationInitialized(ref);
    expect(ref.read(currentAddressProvider), 'Office B');
    expect(ref.read(currentPlaceIdProvider), isNull);
    final savedA =
        await const FlutterSecureStorage().read(key: 'gx_saved_location_a');
    expect(jsonDecode(savedA!)['address'], 'Home A');
    expect(jsonDecode(savedA)['locationId'], 'place-a');
  });

  testWidgets('restoring and replacing a location keeps one label and the pin',
      (tester) async {
    const key = 'gx_saved_location_a';
    FlutterSecureStorage.setMockInitialValues({
      key: jsonEncode({
        'version': 2,
        'locationId': 'outside-coverage',
        'address': 'Mountain View, Mountain View',
        'lat': 37.4,
        'lng': -122.1,
      }),
    });
    late WidgetRef ref;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        currentUserProvider
            .overrideWith((_) => User(id: 'a', phone: 'A', name: 'A')),
      ],
      child: Consumer(builder: (context, widgetRef, _) {
        ref = widgetRef;
        return const SizedBox();
      }),
    ));
    await ref.read(currentUserProvider.future);
    await ensureLocationInitialized(ref);
    expect(ref.read(currentAddressProvider), 'Mountain View');
    expect(ref.read(currentPlaceIdProvider), 'outside-coverage');
    expect(ref.read(currentCityProvider), isNull);
    expect(ref.read(selectedLocationProvider),
        (lat: 37.4, lng: -122.1, address: 'Mountain View'));

    await applyLocation(ref,
        address: 'Kochi, kochi, Kerala', lat: 9.93, lng: 76.27);
    expect(ref.read(currentAddressProvider), 'Kochi, Kerala');
    expect(ref.read(currentPlaceIdProvider), isNull);
    expect(ref.read(selectedLocationProvider),
        (lat: 9.93, lng: 76.27, address: 'Kochi, Kerala'));
    final saved = await const FlutterSecureStorage().read(key: key);
    expect(jsonDecode(saved!)['address'], 'Kochi, Kerala');
    expect(jsonDecode(saved).containsKey('locationId'), isFalse);
  });

  testWidgets('saved address retains its master place without a service city',
      (tester) async {
    HomePickedLocation? picked;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        citiesProvider.overrideWith((_) => const <CityEntry>[]),
        myAddressesProvider.overrideWith((_) => const [
              SavedAddress(
                  id: '1',
                  line: 'Remote town',
                  locationId: 'place-1',
                  lat: 9.33,
                  lng: 76.69),
            ]),
      ],
      child: MaterialApp(
          home: Builder(
              builder: (context) => TextButton(
                    onPressed: () async {
                      picked =
                          await Navigator.of(context).push<HomePickedLocation>(
                        MaterialPageRoute(
                            builder: (_) => const HomeLocationPickerScreen()),
                      );
                    },
                    child: const Text('Choose'),
                  ))),
    ));
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remote town'));
    await tester.pumpAndSettle();
    expect(picked?.locationId, 'place-1');
    expect(picked?.city, isNull);
  });

  for (final replace in [false, true]) {
    testWidgets(
        replace
            ? 'a late GPS match cannot override a newer choice'
            : 'GPS uses a confirmed master place outside service coverage',
        (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final places = _Places();
      late WidgetRef ref;
      await tester.pumpWidget(ProviderScope(
        overrides: [
          currentUserProvider.overrideWith((_) => User(id: 'u', phone: 'test')),
          locationServiceProvider.overrideWithValue(_Location()),
          citiesProvider.overrideWith((_) => const <CityEntry>[]),
          citiesRepositoryProvider.overrideWithValue(places),
        ],
        child: Consumer(builder: (context, widgetRef, _) {
          ref = widgetRef;
          return const SizedBox();
        }),
      ));
      await ref.read(currentUserProvider.future);
      final init = ensureLocationInitialized(ref);
      expect(await places.requested.future, ('Maramon', 'Kerala', 9.33, 76.69));
      if (replace) {
        await applyLocation(ref,
            address: 'New place', lat: 9.9, lng: 76.3, locationId: 'manual');
      }
      places.resolved.complete({'id': 'master-place'});
      await init;
      expect(ref.read(currentPlaceIdProvider),
          replace ? 'manual' : 'master-place');
      expect(ref.read(currentCityProvider), isNull);
    });
  }
}
