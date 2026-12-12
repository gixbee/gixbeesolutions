import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/repositories/worker_repository.dart';
import 'package:gixbee/services/location_bootstrap.dart';
import 'package:gixbee/services/location_service.dart';

void main() {
  testWidgets('restoring and replacing a location keeps one label and the pin',
      (tester) async {
    const key = 'gx_saved_location';
    FlutterSecureStorage.setMockInitialValues({
      key: jsonEncode({
        'address': 'Mountain View, Mountain View',
        'lat': 37.4,
        'lng': -122.1,
      }),
    });
    late WidgetRef ref;
    await tester.pumpWidget(ProviderScope(
      child: Consumer(builder: (context, widgetRef, _) {
        ref = widgetRef;
        return const SizedBox();
      }),
    ));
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
