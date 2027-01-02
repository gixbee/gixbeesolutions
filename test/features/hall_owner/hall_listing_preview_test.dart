import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/events/hall_bookmark.dart';
import 'package:gixbee/features/hall_owner/hall_listing_preview.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/shared/models/business.dart';

void main() {
  testWidgets(
      'A paused hall previews saved photos, parking and prices without booking actions',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 760);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final business = Business(
        id: 'venue',
        name: 'Lotus Convention Centre',
        address: 'Kochi',
        type: 'SERVICE',
        serviceType: 'HALL',
        ownerId: 'owner',
        status: 'VERIFIED');
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      expect(options.method, 'GET');
      final data = switch (options.path) {
        '/businesses/venue/venue' => {
            'plannedHallCount': 2,
            'commonParking': {'car': 47, 'bike': 90},
          },
        '/businesses/venue/halls/lotus/media' => [
            {'url': '/media/entrance.jpg'},
            {'url': '/media/stage.jpg'},
          ],
        _ => fail('Unexpected request ${options.path}'),
      };
      handler.resolve(Response(requestOptions: options, data: data));
    }));
    await tester.pumpWidget(ProviderScope(
        overrides: [
          dioProvider.overrideWithValue(dio),
          myBusinessesProvider.overrideWith((ref) async => [business]),
        ],
        child: MaterialApp(
            home: HallListingPreview(business: business, hall: const {
          'id': 'lotus',
          'name': 'Main hall',
          'packageSaved': true,
          'listingActive': false,
          'spaceType': 'indoor',
          'package': {
            'capacity': {'seat': 275},
            'facilities': ['Lift'],
            'slotOffers': [
              {
                'label': 'Morning',
                'hallFrom': '08:00',
                'hallTo': '12:00',
                'priceNoAc': 20000,
                'discountNoAcPct': 15,
                'offerAc': true,
                'priceAc': 24000
              },
              {'label': 'Evening', 'enabled': false, 'priceNoAc': 30000}
            ]
          },
        }))));
    await tester.pumpAndSettle();
    expect(find.textContaining('This listing is paused'), findsOneWidget);
    expect(find.text('Main hall'), findsOneWidget);
    expect(find.text('Lotus Convention Centre'), findsOneWidget);
    expect(find.text('Kochi'), findsOneWidget);
    expect(find.byType(HallBookmarkButton), findsNothing);
    expect(find.text('Choose time & price'), findsNothing);
    expect(find.text('Photos (2)'), findsOneWidget);
    await tester.ensureVisible(find.text('View all'));
    await tester.tap(find.text('View all'));
    await tester.pumpAndSettle();
    expect(find.text('Hall photos'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('47'), 180);
    expect(find.text('275'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Lift'), 180);
    await tester.scrollUntilVisible(find.text('₹24,000'), 180);
    expect(find.text('₹17,000'), findsOneWidget);
    expect(find.textContaining('Evening'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
