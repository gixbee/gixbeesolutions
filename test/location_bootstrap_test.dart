import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/cities_repository.dart';
import 'package:gixbee/shared/models/user.dart';
import 'package:gixbee/repositories/worker_repository.dart';
import 'package:gixbee/services/location_bootstrap.dart';
import 'package:gixbee/services/location_service.dart';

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
    await applyLocation(ref, address: 'Home A', lat: 1.2, lng: 2.3);
    owner = null;
    await forceLogoutToWelcomeFromWidget(ref);
    expect(ref.read(currentAddressProvider), 'Select Location');
    expect(ref.read(selectedLocationProvider), isNull);
    expect(ref.read(currentCityProvider), isNull);
    owner = 'b';
    ref.invalidate(currentUserProvider);
    await ref.read(currentUserProvider.future);
    await ensureLocationInitialized(ref);
    expect(ref.read(currentAddressProvider), 'Office B');
    final savedA =
        await const FlutterSecureStorage().read(key: 'gx_saved_location_a');
    expect(jsonDecode(savedA!)['address'], 'Home A');
  });

  testWidgets('restoring and replacing a location keeps one label and the pin',
      (tester) async {
    const key = 'gx_saved_location_a';
    FlutterSecureStorage.setMockInitialValues({
      key: jsonEncode({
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
    expect(ref.read(selectedLocationProvider),
        (lat: 37.4, lng: -122.1, address: 'Mountain View'));

    await applyLocation(ref,
        address: 'Kochi, kochi, Kerala', lat: 9.93, lng: 76.27);
    expect(ref.read(currentAddressProvider), 'Kochi, Kerala');
    expect(ref.read(selectedLocationProvider),
        (lat: 9.93, lng: 76.27, address: 'Kochi, Kerala'));
    final saved = await const FlutterSecureStorage().read(key: key);
    expect(jsonDecode(saved!)['address'], 'Kochi, Kerala');
  });
}
