import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/rentals/rental_market.dart';
import 'package:gixbee/features/rentals/rentals_catalog_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/events_repository.dart';
import 'package:gixbee/repositories/rentals_repository.dart';
import 'package:gixbee/services/location_service.dart';
import 'package:gixbee/shared/models/user.dart';

const _store = {
  'id': 's1',
  'name': 'Town Hire',
  'description': 'Local hire specialist',
  'serviceAreas': ['Kottayam'],
  'openingHours': '9 am to 6 pm',
  'location': 'Market Road',
};
const _generator = <String, dynamic>{
  'id': 'gen',
  'businessId': 's1',
  'store': _store,
  'name': 'Diesel generator',
  'vendorName': 'Town Hire',
  'quantity': 3,
  'category': 'TOOLS',
  'rentalTerms': {
    'track': 'equipment',
    'categorySlug': 'power_generators',
    'variant': '5 kVA',
    'rates': {'hourly': 300},
  },
};
Map<String, dynamic> _car(String id, int rate, {bool self = false}) => {
      'id': id,
      'businessId': 's1',
      'store': _store,
      'name': id,
      'category': 'VEHICLE',
      'quantity': 1,
      'rentalTerms': {
        'track': 'vehicle',
        'vehicleType': 'sedans',
        'seats': 4,
        'variant': 'Petrol',
        'rentalMode': self ? 'self_drive' : 'with_driver',
        'driverBatta': 200,
        'rates': {'4h_40km': rate},
      },
    };

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(target, 160,
        scrollable: find
            .byWidgetPredicate(
                (w) => w is Scrollable && w.axisDirection == AxisDirection.down)
            .first,
        maxScrolls: 12);
  }
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<List<RequestOptions>> _open(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(345, 680));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final requests = <RequestOptions>[];
  final dio = Dio();
  Map<String, dynamic>? reservation;
  dio.interceptors.add(InterceptorsWrapper(onRequest: (r, h) {
    requests.add(r);
    final dynamic data = switch (r.path) {
      '/hiring/locations/geography' => {
          'districts': [
            {'id': 'p', 'name': 'Pathanamthitta', 'stateName': 'Kerala'},
            {'id': 'k', 'name': 'Kottayam', 'stateName': 'Kerala'},
          ]
        },
      '/rentals/catalog' => r.queryParameters['districtId'] == 'p'
          ? []
          : [_generator, _car('Dzire', 1800), _car('Ciaz', 1600, self: true)],
      '/rentals' => [_generator],
      '/rentals/gen' => _generator,
      '/rentals/gen/reserve' => reservation = {
          'id': 'r1',
          'code': 'GX-202',
          'item': {'name': 'Diesel generator', 'businessName': 'Town Hire'},
          'status': 'PENDING_OWNER_CONFIRMATION',
          'quantity': 1,
          'startTime': r.data['startTime'],
          'endTime': r.data['endTime'],
          'totalPrice': '900.00',
          'priceBreakdown': {'pricingMode': 'hourly'},
        },
      '/rentals/reservations/my' => [reservation],
      _ => throw StateError('Unexpected request ${r.path}'),
    };
    h.resolve(Response(requestOptions: r, data: data));
  }));
  await tester.pumpWidget(ProviderScope(
      overrides: [
        eventsRepositoryProvider.overrideWithValue(EventsRepository(dio)),
        rentalsRepositoryProvider.overrideWithValue(RentalsRepository(dio)),
        currentUserProvider.overrideWith((_) async =>
            User(id: 'signed-in', phone: '9000001234', name: 'Jo')),
        currentAddressProvider.overrideWith((_) => 'Market Road'),
      ],
      child: MaterialApp(
          home: Builder(
              builder: (context) => Scaffold(
                  body: TextButton(
                      onPressed: () => RentalsCatalogScreen.open(context),
                      child: const Text('Open rentals')))))));
  await _tap(tester, 'Open rentals');
  expect(find.textContaining('No rentals in Pathanamthitta'), findsOneWidget);
  await _tap(tester, 'Pathanamthitta, Kerala');
  await tester.enterText(find.byType(TextField), 'kotta');
  await tester.pumpAndSettle();
  await _tap(tester, 'Kottayam');
  expect(find.text('1 available'), findsOneWidget);
  expect(find.text('2 available'), findsOneWidget);
  expect(
      requests
          .where((r) => r.path == '/rentals/catalog')
          .map((r) => r.queryParameters['districtId']),
      ['p', 'k']);
  return requests;
}

void main() {
  test(
      'every price boundary belongs to one preset and driver batta is included once',
      () {
    for (final price in [1999, 2000, 5000, 5001, 10000, 10001]) {
      final listing = RentalListing(_car('car', price - 200));
      expect(listing.price.$1, price);
      expect(
          rentalBudgets.values.skip(1).where((b) => inRentalBudget(listing, b)),
          hasLength(1));
    }
    expect(RentalListing(_car('car', 1600, self: true)).price.$1, 1600);
    expect(RentalListing(_generator).price.$1, 900);
    expect(RentalListing(_generator).matches(['genset']), isTrue);
    expect(RentalListing({..._generator, 'minHoursToRent': 6}).price,
        (1800, '6 h'));
  });

  test('district counts include all pages exactly once', () async {
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (r, h) {
      final q = r.queryParameters;
      expect(q['districtId'], 'district');
      h.resolve(Response(
          requestOptions: r,
          data: q['page'] == 1
              ? List.generate(q['limit'], (i) => {'id': i})
              : [
                  {'id': 99},
                  {'id': 100}
                ]));
    }));
    final rows =
        await RentalsRepository(dio).districtCatalog('district', CancelToken());
    expect(rows, hasLength(101));
    expect(rows.last['id'], 100);
  });

  testWidgets(
      'vehicle mode, price presets, search, reset and back work in one district',
      (tester) async {
    await _open(tester);
    await _tap(tester, 'Car & Traveller');
    expect(find.byType(RangeSlider), findsOneWidget);
    tester
        .widget<RangeSlider>(find.byType(RangeSlider))
        .onChanged!(const RangeValues(1600, 1800));
    await tester.pumpAndSettle();
    expect(find.text('₹1,600 – ₹1,800 · 1 match'), findsOneWidget);
    expect(find.text('With driver (0)'), findsOneWidget);
    await _tap(tester, 'Any budget (2)');
    // Return to the mode row above the price panel on narrow screens.
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(find.text('With driver (1)'), findsOneWidget);
    await _tap(tester, 'Self drive (1)');
    await _tap(tester, 'Under ₹2,000 (1)');
    await _tap(tester, 'Browse all');
    expect(find.text('Ciaz'), findsOneWidget);
    expect(find.text('Dzire'), findsNothing);
    await tester.enterText(find.byType(TextField), 'No match');
    await tester.pumpAndSettle();
    await _tap(tester, 'Clear filters and search');
    expect(find.text('2 listings'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Petrol dzire');
    await tester.pumpAndSettle();
    expect(find.text('1 listing'), findsOneWidget);
    expect(find.text('Ciaz'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Vehicle type'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Kottayam, Kerala'), findsOneWidget);
  });

  testWidgets(
      'Find more rentals returns to the selected district without reopening checkout',
      (tester) async {
    final calls = await _open(tester);
    await _tap(tester, 'Equipment & Event');
    await _tap(tester, 'Browse all');
    await _tap(tester, 'Diesel generator');
    await _tap(tester, 'Check availability & request');
    await _tap(tester, 'Request booking');
    await _tap(tester, 'Find more rentals');
    expect(find.text('Kottayam, Kerala'), findsOneWidget);
    expect(find.text('Request booking'), findsNothing);
    expect(calls.where((r) => r.method == 'POST'), hasLength(1));
  });

  testWidgets('district → equipment → provider → booking → signed-in request',
      (tester) async {
    final calls = await _open(tester);
    await _tap(tester, 'Equipment & Event');
    await _tap(tester, 'Power & Generators');
    await _tap(tester, 'Diesel generator');
    await _tap(tester, 'View all from Town Hire');
    expect(find.text('Service areas · Kottayam'), findsOneWidget);
    expect(find.text('9 am to 6 pm'), findsOneWidget);
    expect(calls.last.queryParameters['businessId'], 's1');
    await _tap(tester, 'View & book');
    await _tap(tester, 'Check availability & request');
    await _tap(tester, 'Request booking');
    expect(find.text('Request GX-202'), findsOneWidget);
    await _tap(tester, 'View my requests');
    expect(find.text('My requests'), findsOneWidget);
    expect(find.textContaining('GX-202'), findsWidgets);
    expect(calls.where((r) => r.method == 'POST').single.path,
        '/rentals/gen/reserve');
    expect(calls.last.path, '/rentals/reservations/my');
  });
}
